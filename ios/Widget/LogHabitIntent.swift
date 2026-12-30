import AppIntents
import WidgetKit
import FoxBuddyKit

/// Logs a tap habit (a glass of water, done reading) from the widget, without opening the app. He reacts in the
/// widget the way he does in the den: he looks over at the thing it feeds, and his line says something about it.
struct LogHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a Habit"
    static var description = IntentDescription("Marks a habit done, or adds one to it, in Fox Buddy's den.")

    @Parameter(title: "Habit ID") var habitID: String

    init() {}
    init(habitID: String) { self.habitID = habitID }

    func perform() async throws -> some IntentResult {
        var reaction: (still: String, line: String)?
        LedgerStore.shared().update { l in
            guard let h = l.habits.first(where: { $0.id == habitID && $0.source == .tap }) else { return }
            let day = Day(Date()), before = l.completion(h, on: day), wasGood = l.isGood(day)
            l.tapCycle(h, on: day)
            let after = l.completion(h, on: day)
            if after > before { reaction = WidgetReaction.after(logging: h, in: l, on: day, wasGood: wasGood) }
            else { reaction = ("awake", "Taken back. He's pretending he didn't see.") }
        }
        if let reaction { WidgetReaction.set(reaction.still, line: reaction.line) }
        UsageStore.shared().record(.init(at: Date(), kind: .widgetLog, detail: habitID))
        Analytics.shared.log("habit_logged", ["where": "widget", "habit": Analytics.habitKind(habitID)])
        await Analytics.shared.flush()            // the widget's process doesn't last: send it now
        let ledger = LedgerStore.shared().load()
        DenNotifications.refresh(ledger)
        await MacLink.push(ledger)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// How he reacts in the widget when a habit is logged (there or in the app): a still of him, for a minute or so,
/// then back to his usual pose, and a line, for a while longer. (Widgets can't animate; the swap gets a transition.)
enum WidgetReaction {
    private static var store: UserDefaults? { UserDefaults(suiteName: FoxBuddy.appGroup) }
    static let lasts: TimeInterval = 75
    static let lineLasts: TimeInterval = 45 * 60

    /// The still and line for a habit just logged (more of it, or done): the good-day moment if it made one.
    static func after(logging h: Habit, in l: Ledger, on day: Day, wasGood: Bool) -> (still: String, line: String) {
        if !wasGood, l.isGood(day) { return ("w-content", Journal.goodDayAside(day)) }
        return (still(for: h), Journal.aside(h, in: l, on: day))
    }
    /// Him, reacting to one habit: reading gets his book out, family time a blush, anything else a look over at
    /// the thing in his room it feeds.
    static func still(for h: Habit) -> String {
        switch h.id {
        case "read": return "w-read"
        case "family": return "w-happy"
        default: return "w-glance-\(h.meter.rawValue)"
        }
    }
    static func set(_ still: String, line: String? = nil) {
        store?.set(still, forKey: "widgetReaction")
        store?.set(Date().addingTimeInterval(lasts).timeIntervalSince1970, forKey: "widgetReactionUntil")
        if let line {
            store?.set(line, forKey: "widgetLine")
            store?.set(Date().addingTimeInterval(lineLasts).timeIntervalSince1970, forKey: "widgetLineUntil")
        }
    }
    /// The reaction showing now, and when it ends.
    static func current(at date: Date = Date()) -> (still: String, until: Date)? {
        guard let s = store?.string(forKey: "widgetReaction"), let t = store?.double(forKey: "widgetReactionUntil"), t > date.timeIntervalSince1970 else { return nil }
        return (s, Date(timeIntervalSince1970: t))
    }
    /// What he said about the last log, while it's still recent.
    static func line(at date: Date = Date()) -> String? {
        guard let s = store?.string(forKey: "widgetLine"), let t = store?.double(forKey: "widgetLineUntil"), t > date.timeIntervalSince1970 else { return nil }
        return s
    }
}
