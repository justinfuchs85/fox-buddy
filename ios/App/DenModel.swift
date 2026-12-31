import Foundation
import SwiftUI
import UIKit
import WidgetKit
import FoxBuddyKit

/// The den's state for the app: the ledger, today's vitals and his look. Every change goes through here, so
/// the file, the widget and the screen stay in step.
@MainActor
final class DenModel: ObservableObject {
    @Published private(set) var ledger: Ledger
    @Published private(set) var vitals = Vitals()
    @Published private(set) var look = FoxLook(mood: "awake", line: "", low: nil)
    /// The den's colour (Settings › Colour). Changing it redraws the app, the widgets and the Watch.
    @Published var tint: DenTint = Theme.tint {
        didSet {
            guard tint != oldValue else { return }
            DenTint.current = tint
            Theme.tint = tint
            Foxglove.applyAppearance()
            WidgetCenter.shared.reloadAllTimelines()
            WatchLink.shared.send(ledger)
            Analytics.shared.log("setting", ["name": "tint", "value": tint.rawValue])
        }
    }
    @Published var healthState: HealthSync.State = .unknown
    @Published var onboarded: Bool { didSet { UserDefaults.standard.set(onboarded, forKey: "onboarded") } }
    /// The tour stop showing now, or nil when the tour isn't running.
    @Published var tour: TourStop? = nil
    /// Set once the tour has been seen through or skipped, so it doesn't start again by itself.
    @Published var toured: Bool { didSet { UserDefaults.standard.set(toured, forKey: "toured") } }
    /// A clip for the fox to play once (a habit filling up, a milestone, a poke).
    @Published var celebrate: String? = nil
    /// His hello the first time you open the den each day; shown in place of his usual line for a bit.
    @Published var greeting: String? = nil
    /// Today's find: drawn into the den a moment after his hello, and his line until you log something.
    var find: Find { Find.of(today) }
    @Published var findShown = true
    @Published var findLine = true
    /// A streak milestone just reached (7, 30, 100, 365 days), for the banner.
    @Published var milestone: (habit: Habit, days: Int)? = nil
    /// Room pieces drawn in since you last looked (the morning after the good day that earned them).
    @Published var newPieces: [RoomPiece] = []
    /// What he says the moment you log something, in place of his usual line for a few seconds.
    @Published var aside: String? = nil
    private var asideTask: Task<Void, Never>?
    /// Goes up each time today becomes a good day while you're watching (for the week strip and the haptic).
    @Published var goodDayNow = 0
    /// His line under the den: what he just said about a log, his hello, today's find, or his usual line.
    var line: String { aside ?? greeting ?? (findLine ? find.line : look.line) }

    let store = LedgerStore.shared()
    let backup = CloudBackup()
    /// Set when this phone's den came back from iCloud, so his first hello is a welcome back.
    private var restored = false
    private var demo = false
    let health = HealthSync()
    var today: Day { Day(Date()) }
    /// The day the habit tiles log to: today, or one of the last six days to fill in something you forgot.
    @Published var selectedDay = Day(Date())
    /// The last seven days, oldest first, ending today.
    var week: [Day] { (0..<7).reversed().map { today.adding(-$0) } }
    var isToday: Bool { selectedDay == today }

    init() {
        ledger = store.load()
        onboarded = UserDefaults.standard.bool(forKey: "onboarded")
        toured = UserDefaults.standard.bool(forKey: "toured")
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-demoDen") { ledger = Self.demo(); onboarded = true; demo = true; toured = true }
        if ProcessInfo.processInfo.arguments.contains("-demoTour") { toured = false }
        #endif
        if !demo { recordProgress() }
        recompute()
        health.onChange = { [weak self] in Task { await self?.syncHealth() } }
        if !demo {
            backup.onRemote = { [weak self] remote in self?.mergeFromCloud(remote) }
            backup.start()
            // a habit logged on the Watch (applied to the file by WatchLink): read it again
            NotificationCenter.default.addObserver(forName: .denChangedElsewhere, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.ledger = self.store.load(); self.recompute(); self.backup.push(self.ledger)
                }
            }
        }
    }

    #if DEBUG
    /// A made-up fortnight for screenshots (launched with -demoDen in a simulator). Never saved.
    static func demo() -> Ledger {
        let t = Day(Date())
        let span = ProcessInfo.processInfo.arguments.contains("-demoLong") ? 170 : 20
        var l = Ledger(started: t.adding(-span))
        for back in 1...span {
            let d = t.adding(-back)
            for h in l.habits {
                let miss = (back * 7 + h.id.count * 3) % 9 == 0
                l.set(h.id, on: d, to: miss ? h.target * 0.4 : h.target)
            }
        }
        l.set("steps", on: t, to: 9412); l.set("exercise", on: t, to: 17); l.set("sleep", on: t, to: 7.4)
        l.set("water", on: t, to: 4); l.set("family", on: t, to: 1)
        l.recordProgress(today: t)
        l.letter(today: t, hour: 18)
        return l
    }
    #endif

    // MARK: the long clock

    /// Writes down finished good days and finished months; anything newly drawn into his room gets announced.
    func recordProgress() {
        var added: [RoomPiece] = []
        let hour = Calendar.current.component(.hour, from: Date())
        ledger = store.update { added = $0.recordProgress(today: today); $0.letter(today: today, hour: hour) }
        if !added.isEmpty {
            newPieces = added
            for p in added { Analytics.shared.log("piece_drawn", ["piece": p.rawValue, "by": "good_days"]) }
        }
        scheduleHeadsUp()
    }
    /// The 8 a.m. "something new in his den" heads-up, if today will draw something in (and it's turned on).
    func scheduleHeadsUp() {
        guard !demo else { return }
        DenNotifications.refresh(ledger)
        pushToMac()
        backup.push(ledger)
        WatchLink.shared.send(ledger)
    }

    // MARK: the iCloud copy

    /// A copy from iCloud (another device, or the backup on a new phone): put together with this den,
    /// keeping the most of everything. A new phone still goes through the welcome pages (Apple Health and
    /// notifications are asked for per phone), but skips the tour.
    func mergeFromCloud(_ remote: Ledger) {
        let merged = ledger.merged(with: remote)
        guard merged != ledger else { return }
        let wasEmpty = !ledger.hasHistory
        ledger = store.update { $0 = $0.merged(with: remote) }
        if wasEmpty, remote.hasHistory {
            restored = true
            toured = true
            UserDefaults.standard.set(true, forKey: "healthCatchUp")    // the backup has no Health numbers: read them all again
            Task { await syncHealth() }
        }
        recordProgress()
        recompute()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Your own file (Settings › Backup › Open a Saved Copy): put together the same way.
    func importCopy(_ copy: Ledger) { mergeFromCloud(copy) }

    /// Tells the desktop fox (if paired), a couple of seconds after the last change.
    private var macPush: Task<Void, Never>?
    func pushToMac() {
        guard !demo, MacLink.pairing != nil else { return }
        macPush?.cancel()
        macPush = Task { [ledger] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await MacLink.push(ledger)
        }
    }

    /// This month's page, with the room as it stands (written-down good days only), for sharing.
    var pageNow: SketchPage {
        var p = ledger.page(for: today.monthKey, today: today)
        p.goodDaysSoFar = goodDaysKept
        p.asksSoFar = ledger.asksDone()
        return p
    }

    /// Good days written down (finished days only: the room only changes overnight, and never goes back).
    var goodDaysKept: Int { ledger.goodDays.count }
    var built: [RoomPiece] { ledger.builtPieces }

    // MARK: his journal, his ask, his letter

    /// Today's entry (the find goes in once he's shown it).
    var journal: JournalEntry {
        Journal.entry(ledger, on: today, hour: Calendar.current.component(.hour, from: Date()), find: findShown ? find : nil, latest: latestLog)
    }
    /// The habit logged most recently today (kept on this phone only), so his journal can mention it first.
    @Published private(set) var latestLog: String? = {
        guard let v = UserDefaults.standard.string(forKey: "latestLog"), v.hasPrefix(Day(Date()).key + "|") else { return nil }
        return String(v.dropFirst(11))
    }()
    private func noteLog(_ h: Habit) {
        latestLog = h.id
        UserDefaults.standard.set(today.key + "|" + h.id, forKey: "latestLog")
    }
    /// Say something for a few seconds, then go back to his usual line.
    private func say(_ text: String) {
        withAnimation { aside = text }
        asideTask?.cancel()
        asideTask = Task { try? await Task.sleep(for: .seconds(6)); guard !Task.isCancelled else { return }; withAnimation { aside = nil } }
    }
    /// This week's ask, and how far along it is.
    var ask: Ask? { ledger.asks[today.weekStart().key] }
    var askProgress: Int { ask.map { ledger.progress($0, today: today) } ?? 0 }
    var askHabit: Habit? { ask.flatMap { a in ledger.habits.first { $0.id == a.habitID } } }

    /// The newest letter, and whether it's been opened.
    var letter: Letter? {
        ledger.letterWeek(today: today, hour: Calendar.current.component(.hour, from: Date())).flatMap { ledger.letters[$0.key] }
    }
    @Published private(set) var lettersRead: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "lettersRead") ?? [])
    func markRead(_ l: Letter) {
        if !lettersRead.contains(l.week) { Analytics.shared.log("letter_opened") }
        lettersRead.insert(l.week)
        UserDefaults.standard.set(Array(lettersRead), forKey: "lettersRead")
    }
    var allLetters: [Letter] { ledger.letters.values.sorted { $0.week > $1.week } }

    /// Which thing in his room is open (tapped), for its sheet.
    @Published var object: Meter? = nil { didSet { if let m = object { Analytics.shared.log("object_opened", ["thing": m.rawValue]) } } }

    // MARK: the tour

    func startTour() { selectedDay = today; tour = TourStop.allCases.first }
    func nextTourStop() {
        guard let t = tour else { return }
        if let n = TourStop(rawValue: t.rawValue + 1) { tour = n } else { endTour() }
    }
    func endTour() {
        if let t = tour { Analytics.shared.log("tour", ["ended_at": "\(t)", "finished": TourStop(rawValue: t.rawValue + 1) == nil ? "yes" : "no"]) }
        tour = nil; toured = true
    }

    func recompute() {
        vitals = VitalsEngine.vitals(ledger, on: today)
        look = FoxLook.from(vitals, hour: Calendar.current.component(.hour, from: Date()))
    }

    private func change(_ edit: (inout Ledger) -> Void) {
        var reached = false
        let before = ledger.builtCount()
        let today = today
        ledger = store.update { l in edit(&l); reached = l.updateAsk(today: today) }
        // the week's ask, reached just now: the next piece of his room, straight away
        if reached, ledger.builtCount() > before {
            newPieces = Array(RoomPiece.allCases[before..<ledger.builtCount()])
            Analytics.shared.log("ask_reached")
            for p in newPieces { Analytics.shared.log("piece_drawn", ["piece": p.rawValue, "by": "ask"]) }
        }
        recompute()
        scheduleHeadsUp()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Back in the app: read the file again (the widget may have logged something), then Apple Health.
    func refresh() {
        if selectedDay > today || selectedDay < today.adding(-6) { selectedDay = today }
        if demo { recompute(); return }
        ledger = store.load()
        recordProgress()
        recompute()
        Task { await openedDen() }
    }

    func syncHealth() async {
        healthState = health.state
        guard health.state == .allowed else { return }
        // Usually the last fortnight; after a restore from iCloud, the whole year and more, once.
        let catchUp = UserDefaults.standard.bool(forKey: "healthCatchUp")
        let found = await health.lastDays(catchUp ? 400 : 14, habits: ledger.activeHabits.filter(\.fromHealth))
        if catchUp { UserDefaults.standard.set(false, forKey: "healthCatchUp") }
        guard !found.isEmpty else { return }
        if catchUp {
            change { l in for (day, values) in found { for (id, v) in values { l.set(id, on: day, to: v) } }; l.refillHealthTotals(today: today) }
        }
        let healthHabits = ledger.activeHabits.filter(\.fromHealth)
        let before = Dictionary(uniqueKeysWithValues: healthHabits.map { ($0.id, (ledger.completion($0, on: today), Streak.of($0, in: ledger, today: today))) })
        let wasGood = ledger.isGood(today)
        change { l in for (day, values) in found { for (id, v) in values { l.set(id, on: day, to: v) } } ; l.trim() }
        // the first of them that went up today gets the same reaction as a tap (one, so he isn't busy for a minute)
        for h in healthHabits {
            guard let pair = before[h.id], ledger.completion(h, on: today) > pair.0 + 0.001 else { continue }
            // before his hello (the first open of the day), his hello covers it: just note it for the journal
            if UserDefaults.standard.string(forKey: "greetedDay") != today.key { noteLog(h); break }
            logged(h, on: today, wasGood: wasGood, filled: pair.0 < 1 && ledger.completion(h, on: today) >= 1, streakBefore: pair.1, from: "health")
            break
        }
    }

    func connectHealth() async {
        await health.requestAccess()
        healthState = health.state
        health.watchInBackground()
        await syncHealth()
    }

    // MARK: habits

    /// Log one (or tick it off) on the selected day. True when that filled the habit up.
    @discardableResult
    func tap(_ habit: Habit) -> Bool {
        greeting = nil; findLine = false
        if !demo { UsageStore.shared().record(.init(at: Date(), kind: .log, detail: habit.id)) }
        let day = selectedDay
        let before = ledger.completion(habit, on: day), streak = Streak.of(habit, in: ledger, today: today)
        let wasGood = ledger.isGood(day)
        change { $0.tapCycle(habit, on: day) }
        let after = ledger.completion(habit, on: day)
        let filled = before < 1 && after >= 1
        if after > before { logged(habit, on: day, wasGood: wasGood, filled: filled, streakBefore: streak) }
        return filled
    }

    /// Something logged just now: he reacts to that habit (looking over at the thing in his room it feeds), says
    /// something about it, and his journal mentions it. If it made today a good day, that's the bigger moment.
    private func logged(_ habit: Habit, on day: Day, wasGood: Bool, filled: Bool, streakBefore: Streak, from place: String = "den") {
        Analytics.shared.log("habit_logged", ["where": place, "habit": Analytics.habitKind(habit.id), "day": day == today ? "today" : "earlier",
                                              "filled": filled ? "yes" : "no"])
        guard day == today else { if filled { react(to: habit, streakBefore: streakBefore, filled: true) }; return }
        noteLog(habit)
        let r = WidgetReaction.after(logging: habit, in: ledger, on: day, wasGood: wasGood)
        WidgetReaction.set(r.still, line: r.line)
        if !wasGood, ledger.isGood(day) {
            Analytics.shared.log("good_day", ["habits_active": String(ledger.activeHabits.count)])
            goodDayNow += 1
            say(Journal.goodDayAside(day))
            let milestone = Streak.newMilestone(before: streakBefore, after: Streak.of(habit, in: ledger, today: today))
            if let m = milestone { self.milestone = (habit, m); play("tap_dubstep_idle") } else { play("den_goodday") }
            return
        }
        say(Journal.aside(habit, in: ledger, on: day))
        if filled { react(to: habit, streakBefore: streakBefore, filled: true) } else { play(Self.logClip(for: habit)) }
    }

    /// Each habit's small reaction when you log some of it (the bigger move is for filling it up).
    static func logClip(for habit: Habit) -> String {
        ["water", "steps", "exercise", "sleep", "read", "family"].contains(habit.id) ? "den_log_\(habit.id)" : "den_log_\(habit.meter.rawValue)"
    }

    /// Take one back (a glass logged by mistake), or untick it.
    func untap(_ habit: Habit) {
        let day = selectedDay, a = ledger.amount(habit.id, on: day)
        guard a > 0 else { return }
        change { $0.set(habit.id, on: day, to: habit.target <= 1 ? 0 : max(0, a - 1)) }
        Analytics.shared.log("habit_untapped", ["habit": Analytics.habitKind(habit.id)])
    }

    func completion(_ habit: Habit) -> Double { ledger.completion(habit, on: selectedDay) }
    var doneCount: Int { ledger.activeHabits.filter { completion($0) >= 1 }.count }
    var goodDays: Int { ledger.goodDayStreak(today: today) }

    // MARK: when the app is open (for the usage log)

    /// Where the next open came from: set by the widget link or a notification just before the app comes up.
    var pendingSource: String?
    private var openedAt: Date?

    func sessionStarted() {
        guard !demo, openedAt == nil else { return }
        openedAt = Date()
        Analytics.shared.began(at: openedAt!)
        Task {
            try? await Task.sleep(for: .milliseconds(400))           // the widget link or notification lands just after
            let d = UserDefaults.standard
            let source = pendingSource ?? d.string(forKey: "pendingSource") ?? "icon"
            UsageStore.shared().record(.init(at: openedAt ?? Date(), kind: .open, detail: source))
            Analytics.shared.opened(from: source, at: openedAt ?? Date())
            dailyState()
            pendingSource = nil; d.removeObject(forKey: "pendingSource")
            await Analytics.shared.flush()
        }
    }
    /// Once a day: how the app is set up (counts and switches only), so features can be weighed against how many
    /// people have them on.
    private func dailyState() {
        let d = UserDefaults.standard
        guard d.string(forKey: "analyticsStateDay") != today.key else { return }
        d.set(today.key, forKey: "analyticsStateDay")
        let l = ledger
        Task { @MainActor in
            let widgets: [WidgetInfo] = await withCheckedContinuation { c in
                WidgetCenter.shared.getCurrentConfigurations { c.resume(returning: (try? $0.get()) ?? []) }
            }
            let kinds = Set(widgets.map { "\($0.family)" }).sorted().joined(separator: ",")
            Analytics.shared.log("daily_state", [
                "habits_active": String(l.activeHabits.count),
                "habits_custom": String(l.activeHabits.filter { Analytics.habitKind($0.id) == "custom" }.count),
                "health": healthState == .allowed ? "on" : "off",
                "backup": backup.enabled ? "on" : "off",
                "mac_link": MacLink.pairing != nil ? "on" : "off",
                "watch": WatchLink.shared.paired ? "on" : "off",
                "widgets": kinds.isEmpty ? "none" : kinds,
                "good_days": String(min(l.goodDays.count, 999)),
                "days_since_start": String(max(0, Calendar.current.dateComponents([.day], from: l.started.date(), to: today.date()).day ?? 0)),
            ])
        }
    }

    func sessionEnded() {
        guard let t = openedAt else { return }
        UsageStore.shared().record(.init(at: Date(), kind: .close, seconds: Date().timeIntervalSince(t)))
        Analytics.shared.closed()
        openedAt = nil
        // send what's queued before iOS suspends the app (it allows a few seconds for this)
        let task = UIApplication.shared.beginBackgroundTask(withName: "usage")
        Task {
            await Analytics.shared.flush()
            UIApplication.shared.endBackgroundTask(task)
        }
    }

    // MARK: saying hello

    /// The first time the den is opened each day (after the welcome pages, and not mid-tour): he waves and
    /// says something for the time of day and how things stand.
    /// When the den comes on screen: catch up with Apple Health first (so he knows how you slept), then the
    /// morning news if it's the first time today, and mark today's find as seen for the widget.
    func openedDen() async {
        await syncHealth()
        greetIfNew()
        FindSeen.mark(today)
        pushToMac()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The first time each day: he waves and says hello (with how you slept and how yesterday went), then
    /// today's find draws itself in and becomes his line; any new part of his room is announced after.
    func greetIfNew(now: Date = Date()) {
        let d = UserDefaults.standard, key = today.key
        guard onboarded, tour == nil, d.string(forKey: "greetedDay") != key else { return }
        if latestLog != nil, !(d.string(forKey: "latestLog") ?? "").hasPrefix(key) { latestLog = nil }   // yesterday's
        findShown = false; findLine = false
        let lastOpen = d.string(forKey: "greetedDay").flatMap { Day(key: $0) }
        d.set(key, forKey: "greetedDay")
        if restored {
            restored = false
            greeting = "You're back. He kept everything: \(ledger.goodDays.count) good \(ledger.goodDays.count == 1 ? "day" : "days") and every drawing."
        } else {
            greeting = Self.greeting(ledger: ledger, today: today, hour: Calendar.current.component(.hour, from: now),
                                     away: lastOpen.map { Calendar.current.dateComponents([.day], from: $0.date(), to: today.date()).day ?? 0 } ?? 0)
        }
        // before 11 he's still waking up: a yawn and a stretch first; later it's straight to the wave
        let morning = Calendar.current.component(.hour, from: now) < 11
        play(morning ? "den_morning" : "den_hello")
        let find = find
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.easeOut(duration: 0.9)) { findShown = true }
            // once he's done waving, he goes and sniffs today's find
            try? await Task.sleep(for: .seconds(morning ? 4.6 : 2.4))
            play("den_sniff_\(find.spot.rawValue)")
            try? await Task.sleep(for: .seconds(morning ? 1.8 : 4.0))
            withAnimation { greeting = nil; findLine = true }
        }
    }

    /// What he says. Picks from a few per situation, by day, so it isn't the same line every morning.
    static func greeting(ledger: Ledger, today: Day, hour: Int, away: Int) -> String {
        let n = Int(today.key.suffix(2)) ?? 0
        func pick(_ a: [String]) -> String { a[n % a.count] }
        let hs = ledger.activeHabits
        let done = hs.filter { ledger.completion($0, on: today) >= 1 }.count
        let yesterdayGood = ledger.goodDays.contains(today.adding(-1).key)
        let slept = hs.first { $0.source == .sleepHours }.map { ledger.amount($0.id, on: today) } ?? 0
        let run = ledger.goodDayStreak(today: today)

        if away >= 3 { return pick(["There you are. He kept the bed warm.", "Oh, hello. He was starting to wonder.", "Welcome back. Nothing's gone anywhere."]) }
        switch hour {
        case 5..<11:
            let hi = pick(["Good morning.", "Morning.", "Morning. Coffee first, then habits."])
            if slept >= 7 { return "\(hi) \(slept.formatted(.number.precision(.fractionLength(1)))) hours of sleep\(yesterdayGood ? ", and yesterday counted" : ""). He's impressed." }
            if run >= 3 { return "\(hi) That's \(run) good days in a row. No pressure." }
            if yesterdayGood { return "\(hi) Yesterday counted." }
            return "\(hi) " + pick(["New day, clean slate.", "He saved you a spot.", "Whatever yesterday was, it's over."])
        case 11..<17:
            let hi = pick(["Afternoon.", "Good afternoon.", "Oh, it's you. Afternoon."])
            if done == 0, !hs.isEmpty { return "\(hi) Nothing logged yet. He's not judging. Much." }
            return "\(hi) \(done) of \(hs.count) done so far."
        case 17..<22:
            let hi = pick(["Evening.", "Good evening.", "Evening. He's been waiting."])
            if !hs.isEmpty, done == hs.count { return "\(hi) Everything's done. Feet up." }
            return "\(hi) \(done) of \(hs.count) done. Still time."
        default:
            return pick(["It's late. He was asleep.", "Up late? He was asleep, for the record.", "Shh. He's sleeping. Mostly."])
        }
    }

    /// Tapping him: what he does depends on where. His head: he ducks and flicks his ears. His tail: he looks
    /// round at it. His tummy: he giggles. Anywhere else: one of his gags at random.
    /// `at` is where in his square the tap landed (his drawing is 240 across).
    func poke(at: CGPoint? = nil, in size: CGSize = CGSize(width: 1, height: 1)) {
        if let at, size.width > 0, size.height > 0 {
            let x = at.x / size.width * 240, y = at.y / size.height * 240
            switch Self.spot(x: x, y: y) {
            case "head": play("den_tap_head"); Analytics.shared.log("fox_tapped", ["spot": "head"]); return
            case "tail": play("den_tap_tail"); Analytics.shared.log("fox_tapped", ["spot": "tail"]); return
            case "tummy": play("den_tap_tummy"); Analytics.shared.log("fox_tapped", ["spot": "tummy"]); return
            default: break
            }
        }
        Analytics.shared.log("fox_tapped", ["spot": "body"])
        play(["den_pounce", "den_boop", "tap_sneeze_idle", "tap_yawn_idle", "tap_hiccup_idle", "tap_leaf_idle", "tap_peekaboo_idle"].randomElement()!)
    }
    /// Which part of him is at a point in his 240-across drawing (sitting, facing you; his tail is on his right).
    static func spot(x: Double, y: Double) -> String {
        if x > 165, y > 110 { return "tail" }
        if y < 136, x > 66, x < 192 { return "head" }
        if y >= 146, x > 100, x < 158 { return "tummy" }
        return "body"
    }
    /// Touching and holding him: he leans into a scratch.
    func scratch() { play("den_scratch"); Analytics.shared.log("fox_scratched") }

    /// A habit filled up: his move for it, or a dance and the banner for a milestone.
    private func react(to habit: Habit, streakBefore: Streak, filled: Bool) {
        let now = Streak.of(habit, in: ledger, today: today)
        if let m = Streak.newMilestone(before: streakBefore, after: now) {
            milestone = (habit, m)
            play("tap_dubstep_idle")
        } else {
            play(Self.move(for: habit))
        }
    }

    /// Each habit's move when it fills up, from his existing animations.
    static func move(for habit: Habit) -> String {
        switch habit.id {
        case "steps": return "den_zoomies"           // a walk: he zooms around
        case "exercise": return "den_tailchase"      // exercise: chases his tail
        case "sleep": return "den_stretch"               // a good night: a big stretch
        case "read": return "den_log_read"           // his own book comes out
        case "water": return "tap_hiccup_idle"            // all that water
        case "family": return "den_log_family"       // a blush and a wiggle
        default: return ["tap_disco_idle", "tap_floss_idle", "tap_dab_idle"].randomElement()!
        }
    }

    private func play(_ clip: String) {
        if celebrate == clip {                    // the same one again (two taps on his head): clear it first so it replays
            celebrate = nil
            Task { @MainActor in await Task.yield(); self.play(clip) }
            return
        }
        celebrate = clip
        Task { try? await Task.sleep(for: .seconds(5)); if celebrate == clip { celebrate = nil } }   // so the same one can play again
    }
    func setRestDay(_ on: Bool) { change { $0.setRestDay(selectedDay, on) } }
    var isRestDay: Bool { ledger.isRestDay(selectedDay) }

    func save(_ habit: Habit) {
        change { l in
            if let i = l.habits.firstIndex(where: { $0.id == habit.id }) { l.habits[i] = habit } else { l.habits.append(habit) }
            l.habitsChanged = Date()
        }
        if habit.fromHealth { Task { await syncHealth() } }
    }
    func delete(_ habit: Habit) { change { $0.habits.removeAll { $0.id == habit.id }; $0.habitsChanged = Date() } }

    func progressText(_ habit: Habit) -> String {
        let a = ledger.amount(habit.id, on: selectedDay)
        switch habit.source {
        case .steps: return "\(a.formatted(.number.precision(.fractionLength(0)))) of \(habit.target.formatted(.number.precision(.fractionLength(0)))) steps"
        case .exerciseMinutes: return "\(Int(a)) of \(Int(habit.target)) min"
        case .sleepHours: return a == 0 ? "No sleep logged" : "\(a.formatted(.number.precision(.fractionLength(1)))) of \(habit.target.formatted(.number.precision(.fractionLength(0)))) hours"
        case .tap: return habit.target <= 1 ? (a >= 1 ? "Done" : "Tap when done") : "\(Int(a)) of \(Int(habit.target)) \(habit.unit)"
        }
    }
}
