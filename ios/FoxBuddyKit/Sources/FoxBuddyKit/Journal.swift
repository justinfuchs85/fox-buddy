import Foundation

// His journal: one short entry a day, in his own voice, about what actually happened. No numbers in it,
// except the rare notable one ("Best week of walking since October"), which only turns up when it's true.
// Everything comes from the ledger and fixed sets of lines, picked the same way every time for the same
// day, so an entry doesn't shuffle each time the app opens (it only changes when what happened changes).

public struct JournalEntry: Equatable, Sendable {
    public var day: Day
    /// A few sentences, in his voice.
    public var text: String
    /// A notable thing, when there's one: a best-since, or a pattern.
    public var notable: String?
}

public enum Journal {
    /// What a habit is, as a noun: "walking", "reading", "family time".
    public static func gerund(_ h: Habit) -> String {
        switch h.source {
        case .steps: return "walking"
        case .exerciseMinutes: return "exercise"
        case .sleepHours: return "sleep"
        case .tap:
            switch h.id {
            case "read": return "reading"
            case "water": return "water"
            case "family": return "family time"
            default: return h.name.lowercased()
            }
        }
    }

    static func strong(_ h: Habit) -> [String] {
        switch (h.source, h.id) {
        case (.steps, _): return ["You walked a lot, so I napped.", "All that walking. I supervised from the rug.",
                                  "You covered some ground. I covered the rug."]
        case (.exerciseMinutes, _): return ["You exercised. I did one stretch, in solidarity.",
                                            "A workout. I watched. Very supportive watching."]
        case (.sleepHours, _): return ["You slept properly. So did I. Coincidence, probably.",
                                       "A full night's sleep. The bed's looking smug."]
        case (_, "read"): return ["You read. I read over your shoulder. Two words, but good ones.",
                                  "Reading, done. I've started a book too. So far it's mostly the cover."]
        case (_, "water"): return ["All your water. My bowl's jealous.", "Fully watered. Like a plant. A proud plant."]
        case (_, "family"): return ["Family time. I could hear the laughing from here.",
                                    "You saw the family. I hope someone mentioned me."]
        default: return ["\(h.name), done. I wrote it down.", "You did your \(h.name.lowercased()). I noticed."]
        }
    }

    static func low(_ m: Meter) -> [String] {
        switch m {
        case .energy: return ["My bowl's looking light. Not a complaint. An observation.",
                              "Not much moving lately. I've been moving for both of us. Slowly."]
        case .rest: return ["Bed's lumpy. Someone's been staying up.",
                            "Short nights lately. The bed noticed. I noticed the bed noticing."]
        case .spirit: return ["The plant's drooping. It's not saying anything, but I can tell.",
                              "Bit quiet around here. The plant and I are holding it together."]
        case .focus: return ["The desk's a mess. I added to it. Sorry.", "Desk's cluttered. I've been calling it a system."]
        }
    }

    /// Walking and sleep are the two he keeps an eye on. When they fall short he says so, plainly and on your
    /// side: what he noticed, never what it says about you. A short night is an hour or more under the goal
    /// (under 6 of 7 hours); a short walk is under 70% of it, and "barely any" under half.
    /// A run of short days (3 of the last 7) beats a single one; tonight's walk is mentioned only in the evening.
    static func shortfall(_ l: Ledger, on day: Day, about: Day, hour: Int) -> String? {
        // nothing recorded (Watch off, Health not synced yet) isn't a short day, just an unknown one
        func isShort(_ h: Habit, _ d: Day) -> Bool {
            guard d >= l.started, !l.isRestDay(d), l.amount(h.id, on: d) > 0 else { return false }
            return h.source == .sleepHours ? l.amount(h.id, on: d) <= h.target - 1 : l.completion(h, on: d) < 0.7
        }
        for h in l.activeHabits where h.source == .sleepHours || h.source == .steps {
            let sleep = h.source == .sleepHours
            // sleep is counted on the morning after, so "today" is last night; a walk is judged on finished days
            let last = sleep && l.amount(h.id, on: day) > 0 ? day : day.adding(-1)
            let week = (0..<7).map { last.adding(-$0) }.filter { isShort(h, $0) }.count
            if week >= 3 {
                return pick(sleep ? [
                    "That's a few short nights this week. I'm not nagging. I'm just lying very pointedly on the bed.",
                    "Short nights are adding up. I've fluffed the pillow. That's a hint.",
                    "The bed's been lonely most of this week. Tonight would be a good one to win.",
                ] : [
                    "Walks have been short most of this week. The door and I have been making eye contact.",
                    "Not much walking this week. I'm not saying anything. I'm standing by the door, though.",
                    "The rug's getting more walking than you are lately. A short one today would count.",
                ], day, h.id + "-week")
            }
            if isShort(h, last), sleep || l.completion(h, on: last) < 0.5 {
                return pick(sleep ? [
                    "Short night. The bed was made, technically, but not really slept in.",
                    "You were up late. I know because I was too, watching you be up late.",
                ] : [
                    "Barely any walking yesterday. I counted. It didn't take long.",
                    "Yesterday was light on walking. The rug and I covered for you. Badly.",
                ], day, h.id + "-one")
            }
            if !sleep, about == day, hour >= 17, hour < 21, l.amount(h.id, on: day) > 0, l.completion(h, on: day) < 0.5 {
                return pick(["There's still a walk's worth of day left. Just mentioning it.",
                             "Not many steps yet. It's still light-ish out. I'm just saying."], day, h.id + "-tonight")
            }
        }
        return nil
    }

    static func found(_ f: Find) -> String {
        let at: String
        switch f.spot { case .floor: at = "by the rug"; case .desk: at = "on the desk"; case .window: at = "at the window" }
        return "Found \(f.name) \(at). I'm keeping it."
    }

    /// A number picked by the day and a word, the same every time.
    static func dice(_ day: Day, _ salt: String, _ n: Int) -> Int {
        guard n > 0 else { return 0 }
        let h = (day.key + salt).unicodeScalars.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        return Int(h % UInt64(n))
    }
    static func pick(_ lines: [String], _ day: Day, _ salt: String) -> String { lines[dice(day, salt, lines.count)] }

    /// The entry for a day. Before 11 with nothing logged yet today, it's about yesterday. `latest` is the habit
    /// you logged most recently today, if any: he writes about that first, so the page changes as you log.
    public static func entry(_ l: Ledger, on day: Day, hour: Int, find: Find? = nil, latest: String? = nil) -> JournalEntry {
        let notable = Self.notable(l, on: day, hour: hour)
        if l.isRestDay(day) {
            return JournalEntry(day: day, text: "Rest day. I'm resting too. In solidarity, and also because I like it.", notable: notable)
        }
        let loggedToday = l.activeHabits.contains { l.amount($0.id, on: day) > 0 }
        if day == l.started && !loggedToday {
            return JournalEntry(day: day, text: "First page. I've got a good feeling about this.", notable: nil)
        }
        let about = (!loggedToday && hour < 11 && day > l.started) ? day.adding(-1) : day
        var parts: [String] = []
        // just now: whatever you logged last, then whether that made it a good day
        if about == day, let id = latest, let h = l.activeHabits.first(where: { $0.id == id }), l.amount(id, on: day) > 0 {
            parts.append(justNow(h, in: l, on: day))
            if l.isGood(day) { parts.append(goodDayLine(day)) }
            if let find { parts.append(found(find)) }
            return JournalEntry(day: day, text: parts.joined(separator: " "), notable: notable)
        }
        // the best thing about the day: the fullest habit (Health ones only once they're really done)
        let full = l.activeHabits.filter { l.completion($0, on: about) >= 1 }
        if let best = full.max(by: { (l.amount($0.id, on: about) / $0.target, Self.dice(about, $0.id, 97)) < (l.amount($1.id, on: about) / $1.target, Self.dice(about, $1.id, 97)) }) {
            parts.append(pick(strong(best), about, best.id))
        } else if about == day {
            parts.append(hour < 17 ? "Nothing yet today. I'm pacing, but casually." : "Quiet day. I've been keeping the rug warm.")
        } else {
            parts.append("Yesterday was a quiet one. Today's a new page.")
        }
        // walking and sleep, when they've fallen short; otherwise his weakest thing, if it's really low
        let v = VitalsEngine.vitals(l, on: day)
        if let s = shortfall(l, on: day, about: about, hour: hour) {
            parts.append(s)
        } else if let m = v.meters.filter({ (v[$0] ?? 1) < 0.4 }).min(by: { (v[$0] ?? 1) < (v[$1] ?? 1) }),
           l.activeHabits.contains(where: { $0.meter == m }) {
            parts.append(pick(low(m), day, m.rawValue))
        }
        if let find, about == day { parts.append(found(find)) }
        return JournalEntry(day: day, text: parts.joined(separator: " "), notable: notable)
    }

    /// Something notable, rarely: the same weekday missed three weeks running (said on that day, while there's
    /// still time), or a habit's best week in a long while. nil most days.
    public static func notable(_ l: Ledger, on day: Day, hour: Int = 12) -> String? {
        let wd = day.weekdayName()
        if hour < 20 {
            for h in l.activeHabits where h.source == .tap && l.completion(h, on: day) < 1 {
                let past = [7, 14, 21].map { day.adding(-$0) }
                guard past.allSatisfy({ $0 >= l.started && !l.isRestDay($0) }) else { continue }
                if past.allSatisfy({ l.amount(h.id, on: $0) == 0 }), past.contains(where: { d in l.activeHabits.contains { l.amount($0.id, on: d) > 0 } }) {
                    return "Third \(wd) in a row without \(gerund(h)). \(wd)s, huh."
                }
            }
        }
        func count(_ h: Habit, endingAt end: Day) -> Int {
            (0..<7).filter { l.completion(h, on: end.adding(-$0)) >= 1 }.count
        }
        var best: (weeks: Int, text: String)?
        for h in l.activeHabits {
            let now = count(h, endingAt: day)
            guard now >= 4 else { continue }
            var k = 1, beaten = true
            while k <= 26 {
                let end = day.adding(-7 * k)
                if end < l.started { break }
                if count(h, endingAt: end) >= now { beaten = false; break }
                k += 1
            }
            let since = day.adding(-7 * k)
            let text: String
            if beaten {
                guard day.adding(-42) >= l.started else { continue }         // six weeks before "yet" means anything
                text = "Best week of \(gerund(h)) yet. He'd like that noted."
                k = 27
            } else {
                guard k >= 5 else { continue }                              // a month or more: worth saying
                let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MMMM"
                text = "Best week of \(gerund(h)) since \(f.string(from: since.date())). He'd like that noted."
            }
            if best == nil || k > best!.weeks { best = (k, text) }
        }
        return best?.text
    }

    /// The last `n` days' entries, newest first (for Earlier entries).
    public static func entries(_ l: Ledger, before day: Day, count n: Int = 14) -> [JournalEntry] {
        (1...max(1, n)).map { day.adding(-$0) }.filter { $0 >= l.started }.map { entry(l, on: $0, hour: 21) }
    }
}
