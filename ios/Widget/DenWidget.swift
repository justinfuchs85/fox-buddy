import SwiftUI
import WidgetKit
import FoxBuddyKit

@main
struct FoxBuddyWidgets: WidgetBundle {
    var body: some Widget { DenWidget() }
}

struct DenEntry: TimelineEntry {
    let date: Date
    let ledger: Ledger
    let vitals: Vitals
    let look: FoxLook
}

struct DenProvider: TimelineProvider {
    func entry(at date: Date) -> DenEntry {
        let l = LedgerStore.shared().load()
        let v = VitalsEngine.vitals(l, on: Day(date))
        return DenEntry(date: date, ledger: l, vitals: v, look: FoxLook.from(v, hour: Calendar.current.component(.hour, from: date)))
    }
    func placeholder(in context: Context) -> DenEntry { entry(at: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (DenEntry) -> Void) { completion(entry(at: Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<DenEntry>) -> Void) {
        // Every half hour (he falls asleep at 10 PM and wakes at 6 AM); the app and the buttons refresh it sooner.
        let now = Date()
        let entries = (0..<6).map { entry(at: now.addingTimeInterval(Double($0) * 1800)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3 * 3600))))
    }
}

struct DenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "den", provider: DenProvider()) { e in
            DenWidgetView(entry: e).containerBackground(for: .widget) { WidgetBackground() }
        }
        .configurationDisplayName("Den")
        .description("Narmeset and his vitals. Tap to log a habit.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct DenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DenEntry

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: entry.vitals.overall) { Image(systemName: "pawprint.fill") }
                .gaugeStyle(.accessoryCircularCapacity)
                .accessibilityLabel("Narmeset, \(Int(entry.vitals.overall * 100)) percent")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Text("Narmeset").font(.headline)
                Text(entry.look.line).font(.caption).lineLimit(2)
            }
        case .accessoryInline:
            Text("Narmeset: \(entry.look.line)")
        case .systemMedium:
            HStack(spacing: 12) {
                VStack(spacing: 6) { fox.frame(height: 92); meters }
                    .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(tapHabits.prefix(3)) { h in habitButton(h) }
                    if tapHabits.isEmpty { Text(entry.look.line).font(.caption).foregroundStyle(.white.opacity(0.8)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            VStack(spacing: 6) { fox.frame(maxHeight: .infinity); meters }
        }
    }

    private var tapHabits: [Habit] { entry.ledger.activeHabits.filter { $0.source == .tap } }

    @ViewBuilder private var fox: some View {
        if let url = FoxSnapshots.url(entry.look.mood) ?? FoxSnapshots.url("awake"),
           let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
            Image(uiImage: img).resizable().scaledToFit().accessibilityLabel("Narmeset")
        } else {
            Image(systemName: "pawprint.fill").font(.largeTitle).foregroundStyle(Color(red: 1, green: 0.48, blue: 0.27))
        }
    }

    private var meters: some View {
        HStack(spacing: 6) {
            ForEach(entry.vitals.meters, id: \.self) { m in
                Capsule().fill(.white.opacity(0.15)).frame(width: 18, height: 5)
                    .overlay(alignment: .leading) {
                        Capsule().fill(WidgetColors.meter(m)).frame(width: 18 * (entry.vitals[m] ?? 0), height: 5)
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.vitals.meters.map { "\($0.title) \(Int(((entry.vitals[$0] ?? 0) * 100).rounded())) percent" }.joined(separator: ", "))
    }

    private func habitButton(_ h: Habit) -> some View {
        let done = entry.ledger.completion(h, on: Day(entry.date))
        return Button(intent: LogHabitIntent(habitID: h.id)) {
            HStack(spacing: 8) {
                Image(systemName: h.symbol).foregroundStyle(WidgetColors.meter(h.meter)).frame(width: 16)
                Text(h.name).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 2)
                if h.target > 1 { Text("\(Int(entry.ledger.amount(h.id, on: Day(entry.date))))/\(Int(h.target))").font(.caption2.monospacedDigit()) }
                Image(systemName: done >= 1 ? "checkmark.circle.fill" : "circle").foregroundStyle(done >= 1 ? WidgetColors.meter(h.meter) : .white.opacity(0.6))
            }
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}

struct WidgetBackground: View {
    var body: some View {
        LinearGradient(colors: [Color(red: 0.07, green: 0.10, blue: 0.14), Color(red: 0.12, green: 0.17, blue: 0.21)], startPoint: .top, endPoint: .bottom)
    }
}

enum WidgetColors {
    static func meter(_ m: Meter) -> Color {
        switch m {
        case .energy: return Color(red: 1.0, green: 0.74, blue: 0.30)
        case .rest: return Color(red: 0.55, green: 0.66, blue: 1.0)
        case .focus: return Color(red: 0.46, green: 0.86, blue: 0.70)
        case .spirit: return Color(red: 1.0, green: 0.55, blue: 0.66)
        }
    }
}

/// The fox stills the app saves in the app group (FoxView.swift's FoxSnapshots, same file names).
enum FoxSnapshots {
    static func url(_ mood: String) -> URL? {
        guard let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)?
            .appendingPathComponent("fox-\(mood).png"), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }
}
