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
        LedgerStore.shared().update { l in
            if let h = l.habits.first(where: { $0.id == habitID && $0.source == .tap }) { l.tapCycle(h, on: Day(Date())) }
        }
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
