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
    /// Which still of him to show: his mood, a pose for the time of day, or a reaction to a habit just logged.
    let still: String
    /// Today's find, if it hasn't been seen in the app yet (the widget hints at it).
    var unseenFind: Find? = nil
}

struct DenProvider: TimelineProvider {
    func entry(at date: Date, still: String? = nil) -> DenEntry {
        let l = LedgerStore.shared().load()
        let v = VitalsEngine.vitals(l, on: Day(date))
        let look = FoxLook.from(v, hour: Calendar.current.component(.hour, from: date))
        let day = Day(date)
        return DenEntry(date: date, ledger: l, vitals: v, look: look, still: still ?? Self.pose(look.mood, at: date),
                        unseenFind: FindSeen.seen(day) ? nil : Find.of(day))
    }

    /// So he isn't frozen in one pose all afternoon: when he's awake or idle, each half hour picks one of a
    /// few stills for the time of day (waking up and yawning in the morning; looking at a leaf, waving, or
    /// once in a while sunglasses later on). Tired, waiting and asleep stay as they are.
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
        if let r = WidgetReaction.current(at: now) {          // a habit was just logged here: react, then settle
            entries.append(entry(at: now, still: r.still))
            from = r.until
        }
        // then on the half hour, so the poses change with the slots
        let half = Date(timeIntervalSince1970: (from.timeIntervalSince1970 / 1800).rounded(.down) * 1800)
        entries.append(entry(at: from))
        entries += (1..<7).map { entry(at: half.addingTimeInterval(Double($0) * 1800)) }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3 * 3600))))
    }
}

struct DenWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "den", provider: DenProvider()) { e in
            DenWidgetView(entry: e).containerBackground(for: .widget) { WidgetBackground() }
                .widgetURL(URL(string: "foxbuddy://widget"))
        }
        .configurationDisplayName("Den")
        .description("Narmeset and his vitals. Tap to log a habit.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct DenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DenEntry

    private var today: Day { Day(entry.date) }
    private var tapHabits: [Habit] { entry.ledger.activeHabits.filter { $0.source == .tap } }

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
            medium
        default:
            VStack(alignment: .leading, spacing: 8) {
                fox.frame(maxWidth: .infinity, maxHeight: .infinity)
                horizon
                underHim
            }
        }
    }

    /// Four icons wide, two tall: him and his vitals on the left; the day and three habits to tap on the right.
    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                fox.frame(maxWidth: .infinity, maxHeight: .infinity)
                horizon
                underHim
            }
            .frame(width: 112)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(entry.date.formatted(.dateTime.weekday(.wide))).font(WFont.bold(15)).foregroundStyle(WColor.ink)
                    Spacer()
                    Text(doneLine).font(WFont.semibold(11)).foregroundStyle(WColor.muted)
                }
                .padding(.bottom, 6)
                Rectangle().fill(WColor.ink).frame(height: 1.5)
                if tapHabits.isEmpty {
                    Text(entry.look.line).font(WFont.semibold(12)).foregroundStyle(WColor.muted).padding(.top, 8)
                    Spacer(minLength: 0)
                } else {
                    ForEach(Array(tapHabits.prefix(3).enumerated()), id: \.element.id) { i, h in
                        if i > 0 { Rectangle().fill(WColor.line).frame(height: 1) }
                        row(h)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var doneLine: String {
        let hs = entry.ledger.activeHabits
        let n = hs.filter { entry.ledger.completion($0, on: today) >= 1 }.count
        return n == hs.count && n > 0 ? "All done" : "\(n) of \(hs.count)"
    }

    private func row(_ h: Habit) -> some View {
        let c = entry.ledger.completion(h, on: today), done = c >= 1
        let a = Int(entry.ledger.amount(h.id, on: today))
        return Button(intent: LogHabitIntent(habitID: h.id)) {
            HStack(spacing: 8) {
                Image(systemName: h.symbol).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(done ? WColor.sageText : WColor.muted).frame(width: 16)
                Text(h.name).font(WFont.bold(13)).foregroundStyle(WColor.ink).lineLimit(1)
                Spacer(minLength: 4)
                if h.target > 1 { Text("\(a)/\(Int(h.target))").font(WFont.semibold(11)).monospacedDigit().foregroundStyle(WColor.muted) }
                Image(systemName: done || h.target <= 1 ? "checkmark" : "plus")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(done ? WColor.surface : WColor.ink)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 2).fill(done ? WColor.sage : Color.clear))
                    .overlay { if !done { RoundedRectangle(cornerRadius: 2).stroke(WColor.lineStrong, lineWidth: 1) } }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(h.name), \(done ? "done" : h.target > 1 ? "\(a) of \(Int(h.target))" : "not yet")")
    }

    @ViewBuilder private var fox: some View {
        if let img = [entry.still, entry.look.mood, "awake"].lazy.compactMap({ FoxSnapshots.url($0) })
            .compactMap({ try? Data(contentsOf: $0) }).compactMap({ UIImage(data: $0) }).first {
            Image(uiImage: img).resizable().scaledToFit().accessibilityLabel("Narmeset")
                .id(entry.still)
                .transition(.asymmetric(insertion: .scale(scale: 0.85, anchor: .bottom).combined(with: .opacity), removal: .opacity))
        } else {
            Image(systemName: "pawprint.fill").font(.largeTitle).foregroundStyle(WColor.coral)
        }
    }

    /// His vitals, or (until you've opened the app today) a hint that something's waiting in his den.
    @ViewBuilder private var underHim: some View {
        if let f = entry.unseenFind {
            HStack(spacing: 5) {
                Circle().fill(WColor.sage).frame(width: 6, height: 6)
                Text(f.hint).font(WFont.semibold(10)).foregroundStyle(WColor.ink).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(height: 15, alignment: .leading)
        } else {
            meters
        }
    }

    /// The den's horizon, drawn the way the app draws it.
    private var horizon: some View {
        Rectangle().fill(WColor.ink.opacity(0.24)).frame(height: 0.8).padding(.horizontal, -4).padding(.top, -10)
    }

    /// His vitals as four tiny sage bars with their initials.
    private var meters: some View {
        HStack(spacing: 6) {
            ForEach(entry.vitals.meters, id: \.self) { m in
                VStack(alignment: .leading, spacing: 3) {
                    Text(String(m.title.prefix(1))).font(WFont.bold(9)).foregroundStyle(WColor.muted)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(WColor.sunk)
                            Rectangle().fill(WColor.sage).frame(width: g.size.width * (entry.vitals[m] ?? 0))
                        }
                    }
                    .frame(height: 3).clipShape(RoundedRectangle(cornerRadius: 1.5))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.vitals.meters.map { "\($0.title) \(Int(((entry.vitals[$0] ?? 0) * 100).rounded()))" }.joined(separator: ", "))
    }
}

struct WidgetBackground: View {
    var body: some View { WColor.surface }
}

/// Foxglove's dark theme, for the widget (it can't see the app's colours).
enum WColor {
    static let surface = Color(red: 0.039, green: 0.161, blue: 0.224)
    static let sunk = Color(red: 0.027, green: 0.122, blue: 0.173)
    static let ink = Color(red: 0.957, green: 0.929, blue: 0.886)
    static let muted = Color(red: 0.702, green: 0.761, blue: 0.784)
    static let line = Color(red: 0.122, green: 0.271, blue: 0.349)
    static let lineStrong = Color(red: 0.416, green: 0.529, blue: 0.596)
    static let sage = Color(red: 0.498, green: 0.639, blue: 0.569)
    static let sageText = Color(red: 0.655, green: 0.788, blue: 0.714)
    static let coral = Color(red: 1, green: 0.463, blue: 0.341)
}

enum WFont {
    static func bold(_ s: CGFloat) -> Font { .custom("Manrope-Bold", size: s) }
    static func semibold(_ s: CGFloat) -> Font { .custom("Manrope-SemiBold", size: s) }
}

/// The fox stills the app saves in the app group (FoxView.swift's FoxSnapshots, same file names).
enum FoxSnapshots {
    static func url(_ mood: String) -> URL? {
        guard let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)?
            .appendingPathComponent("fox-\(mood).png"), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }
}
