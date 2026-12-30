import SwiftUI
import WidgetKit
import FoxBuddyKit

@main
struct FoxBuddyWidgets: WidgetBundle {
    var body: some Widget {
        DenWidget()
        NextUpWidget()
    }
}

// The widget is a window into his room, not a scoreboard: him in it (the one thing in colour), what he just said,
// how many more habits make a good day, and buttons that log a habit and change what he's doing. On a Clear or
// Tinted Home Screen it turns to glass: the room's lines come from the wallpaper, everything takes the tint, and
// he stays in colour.

struct DenProvider: TimelineProvider {
    func entry(at date: Date, still: String? = nil) -> DenEntry {
        let l = LedgerStore.shared().load(), day = Day(date)
        let v = VitalsEngine.vitals(l, on: day)
        let look = FoxLook.from(v, hour: Calendar.current.component(.hour, from: date))
        let night = look.mood == "night"
        let line = WidgetReaction.line(at: date)
            ?? (night ? "Shh. He's asleep. Mostly." : (FindSeen.seen(day) ? look.line : Find.of(day).hint))
        return DenEntry(date: date, ledger: l, vitals: v, look: look,
                        still: still ?? (night ? "w-sleep" : Self.pose(look.mood, at: date)), line: line)
    }

    /// So he isn't frozen in one pose all afternoon: each half hour picks one of a few stills for the time of day.
    static func pose(_ mood: String, at date: Date) -> String {
        guard mood == "awake" || mood == "idle" else { return mood }
        let c = Calendar.current, hour = c.component(.hour, from: date)
        let slot = (c.ordinality(of: .minute, in: .day, for: date) ?? 0) / 30
        let set = hour < 10 ? [mood, "pose-wake", mood, "pose-yawn"] : [mood, "pose-leaf", mood, "pose-wave", mood, "pose-shades"]
        let pick = set[(slot + c.component(.day, from: date)) % set.count]
        return pick == "pose-shades" && slot % 3 != 0 ? mood : pick
    }
    func placeholder(in context: Context) -> DenEntry { entry(at: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (DenEntry) -> Void) { completion(entry(at: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DenEntry>) -> Void) {
        // Every half hour (he falls asleep at 10 PM and wakes at 6 AM); the app and the buttons refresh it sooner.
        let now = Date()
        var entries: [DenEntry] = []
        var from = now
        if let r = WidgetReaction.current(at: now) {          // a habit was just logged: react, then settle
            entries.append(entry(at: now, still: r.still))
            from = r.until
        }
        let half = Date(timeIntervalSince1970: (from.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
        entries.append(entry(at: from))
        entries += (1..<7).map { entry(at: half.addingTimeInterval(Double($0) * 1800)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3 * 3600))))
    }
}

struct DenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "den", provider: DenProvider()) { e in
            DenWidgetView(entry: e).containerBackground(for: .widget) { WColor.surface }
                .widgetURL(URL(string: "foxbuddy://widget"))
        }
        .configurationDisplayName("His den")
        .description("Narmeset in his room. Log a habit and he reacts.")
        .contentMarginsDisabled()
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

/// A second small widget: the one habit he'd most like you to do next, with a button.
struct NextUpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "next", provider: DenProvider()) { e in
            NextUpView(entry: e).containerBackground(for: .widget) { WColor.surface }
                .widgetURL(URL(string: "foxbuddy://widget"))
        }
        .configurationDisplayName("Next up")
        .description("The habit you most often forget, one tap away.")
        .contentMarginsDisabled()
        .supportedFamilies([.systemSmall])
    }
}

