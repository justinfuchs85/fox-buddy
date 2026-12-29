import AppIntents
import WidgetKit
import FoxBuddyKit

/// Logs a tap habit (a glass of water, done reading) from the widget, without opening the app.
struct LogHabitIntent: AppIntent {
    static var title: LocalizedStringResource = "Log a Habit"
    static var description = IntentDescription("Marks a habit done, or adds one to it, in Fox Buddy's den.")

    @Parameter(title: "Habit ID") var habitID: String

    init() {}
    init(habitID: String) { self.habitID = habitID }

    func perform() async throws -> some IntentResult {
        var reaction: String?
        LedgerStore.shared().update { l in
            guard let h = l.habits.first(where: { $0.id == habitID && $0.source == .tap }) else { return }
            let day = Day(Date()), before = l.completion(h, on: day)
            l.tapCycle(h, on: day)
            let after = l.completion(h, on: day)
            if before < 1, after >= 1 { reaction = WidgetReaction.still(forFilling: h) }
            else if after > before { reaction = "react-one" }
        }
        if let reaction { WidgetReaction.set(reaction) }
        UsageStore.shared().record(.init(at: Date(), kind: .widgetLog, detail: habitID))
        let ledger = LedgerStore.shared().load()
        DenNotifications.refresh(ledger)
        await MacLink.push(ledger)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// How he reacts in the widget when a habit is logged there: a still from that habit's move, for a minute
/// or so, then back to his usual pose. (Widgets can't animate; the swap itself gets a transition.)
enum WidgetReaction {
    private static var store: UserDefaults? { UserDefaults(suiteName: FoxBuddy.appGroup) }
    static let lasts: TimeInterval = 75

    static func still(forFilling h: Habit) -> String {
        ["steps", "exercise", "sleep", "read", "water", "family"].contains(h.id) ? "react-\(h.id)" : "react-done"
    }
    static func set(_ still: String) {
        store?.set(still, forKey: "widgetReaction")
        store?.set(Date().addingTimeInterval(lasts).timeIntervalSince1970, forKey: "widgetReactionUntil")
    }
    /// The reaction showing now, and when it ends.
    static func current(at date: Date = Date()) -> (still: String, until: Date)? {
        guard let s = store?.string(forKey: "widgetReaction"), let t = store?.double(forKey: "widgetReactionUntil"), t > date.timeIntervalSince1970 else { return nil }
        return (s, Date(timeIntervalSince1970: t))
    }
}
