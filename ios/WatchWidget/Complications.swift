import SwiftUI
import WidgetKit
import FoxBuddyKit

@main
struct FoxBuddyComplications: WidgetBundle {
    var body: some Widget { DenComplication() }
}

struct DenComplicationEntry: TimelineEntry {
    let date: Date
    let den: WatchDen?
    let still: String?
}

struct DenComplicationProvider: TimelineProvider {
    func entry(_ date: Date) -> DenComplicationEntry {
        let den = WatchStore.load()
        return DenComplicationEntry(date: date, den: den, still: WatchStore.reaction(at: date) ?? den?.mood)
    }
    func placeholder(in context: Context) -> DenComplicationEntry { entry(Date()) }
    func getSnapshot(in context: Context, completion: @escaping (DenComplicationEntry) -> Void) { completion(entry(Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DenComplicationEntry>) -> Void) {
        // The phone (or a tap on the Watch) refreshes it as things change; midnight starts a new day at 0.
        let now = Date()
        var dates = [now]
        if WatchStore.reaction(at: now) != nil { dates.append(now.addingTimeInterval(61)) }   // back from a reaction
        let midnight = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
        dates.append(midnight)
        completion(Timeline(entries: dates.map(entry), policy: .after(now.addingTimeInterval(3600))))
    }
}

struct DenComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "den-watch", provider: DenComplicationProvider()) { e in
            DenComplicationView(entry: e).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Narmeset")
        .description("Today's habits, and how he's doing.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct DenComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DenComplicationEntry
    private var today: Day { Day(entry.date) }
    private var done: Int { entry.den?.doneCount(today: today) ?? 0 }
    private var total: Int { max(entry.den?.habits.count ?? 0, 1) }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: Double(done), in: 0...Double(total)) {
                Image(systemName: "pawprint.fill")
            } currentValueLabel: {
                Text("\(done)")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .accessibilityLabel("\(done) of \(total) habits done")
        case .accessoryCorner:
            Image(systemName: "pawprint.fill").font(.title3).widgetAccentable()
                .widgetLabel { Gauge(value: Double(done), in: 0...Double(total)) { Text("Habits") } }
                .accessibilityLabel("\(done) of \(total) habits done")
        case .accessoryInline:
            Text("Narmeset · \(done) of \(total)")
        default:
            HStack(spacing: 6) {
                fox.frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(done) of \(total) today").font(.headline).widgetAccentable()
                    Text(line).font(.caption2).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var line: String {
        guard let den = entry.den else { return "Open Fox Buddy on your iPhone." }
        if den.day != today { return "A new day." }
        if done == den.habits.count, done > 0 { return "Everything's done." }
        if den.goodDayStreak > 1 { return "\(den.goodDayStreak) good days in a row" }
        return den.line
    }

    @ViewBuilder private var fox: some View {
        if let d = WatchStore.stillData([entry.still, entry.den?.mood, "awake"].compactMap { $0 }), let img = UIImage(data: d) {
            Image(uiImage: img).resizable().scaledToFit().widgetAccentable().accessibilityLabel("Narmeset")
        } else {
            Image(systemName: "pawprint.fill").font(.title2).widgetAccentable()
        }
    }
}
