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

struct DenEntry: TimelineEntry {
    let date: Date
    let ledger: Ledger
    let vitals: Vitals
    let look: FoxLook
    /// Which still of him to show: a reaction to a habit just logged, asleep at night, or a pose for the time of day.
    let still: String
    /// What he says: about the last log while it's recent, otherwise his usual line (or a hint at today's find).
    let line: String

    var day: Day { Day(date) }
    var night: Bool { look.mood == "night" }
}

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

// MARK: - the families

struct DenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DenEntry

    var body: some View {
        switch family {
        case .accessoryCircular: LockCircle(entry: entry)
        case .accessoryRectangular: LockRect(entry: entry)
        case .accessoryInline: Text("Narmeset: \(entry.line)")
        case .systemMedium: MediumView(entry: entry)
        case .systemLarge: LargeView(entry: entry)
        default: SmallView(entry: entry)
        }
    }
}

/// Him in his room, his line under it. Tapping opens the den.
struct SmallView: View {
    let entry: DenEntry
    var body: some View {
        ZStack(alignment: .topLeading) {
            Scene(entry: entry, layout: .small)
            Text(entry.line)
                .font(WFont.bold(12)).foregroundStyle(WColor.ink).lineSpacing(1).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).offset(y: 124)
        }
    }
}

/// The main one: his room on the left, his line and three habits to tick on the right.
struct MediumView: View {
    let entry: DenEntry
    var body: some View {
        HStack(spacing: 0) {
            Scene(entry: entry, layout: .medium).frame(width: 168)
            VStack(alignment: .leading, spacing: 8) {
                Text(entry.line)
                    .font(WFont.bold(14)).foregroundStyle(WColor.ink).lineLimit(3)
                    .frame(maxWidth: .infinity, minHeight: 54, maxHeight: 54, alignment: .topLeading)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, h in
                        if i > 0 { Rectangle().fill(WColor.line).frame(height: 1) }
                        HabitRow(habit: h, entry: entry, compact: false).frame(height: 28)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 14).padding(.trailing, 14).padding(.leading, 4).padding(.bottom, 10)
        }
    }
    /// Three habits: the ones you tap first, in your order, then Apple Health ones to fill the space.
    private var rows: [Habit] {
        let hs = entry.ledger.activeHabits
        return Array((hs.filter { $0.source == .tap } + hs.filter { $0.source != .tap }).prefix(3))
    }
}

/// The whole room, his line, the week as dots, and every habit.
struct LargeView: View {
    let entry: DenEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Scene(entry: entry, layout: .large).frame(height: 178)
            VStack(alignment: .leading, spacing: 10) {
                Text(entry.line).font(WFont.bold(15)).foregroundStyle(WColor.ink).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
                WeekDots(entry: entry)
                Rectangle().fill(WColor.ink).frame(height: 1.5)
                let hs = Array(entry.ledger.activeHabits.prefix(6))
                VStack(spacing: 0) {
                    ForEach(0..<((hs.count + 1) / 2), id: \.self) { row in
                        HStack(spacing: 14) {
                            ForEach([row * 2, row * 2 + 1], id: \.self) { i in
                                VStack(spacing: 0) {
                                    if i < hs.count { HabitRow(habit: hs[i], entry: entry, compact: true).frame(height: 33) } else { Color.clear.frame(height: 33) }
                                    Rectangle().fill(WColor.line).frame(height: 1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 10)
    }
}

/// Small, next up: one habit, its count, one big button.
struct NextUpView: View {
    @Environment(\.widgetRenderingMode) private var mode
    let entry: DenEntry
    var body: some View {
        let next = entry.ledger.nextUp(today: entry.day)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                StatusMark(entry: entry, compact: true).padding(.top, 2)
                Spacer()
                FoxStill(entry: entry).frame(width: 72, height: 72).padding(.top, -10).padding(.trailing, -8)
            }
            .frame(height: 58, alignment: .top)
            if let h = next {
                let a = Int(entry.ledger.amount(h.id, on: entry.day))
                Text(h.name).font(WFont.heavy(22)).foregroundStyle(WColor.ink).lineLimit(1).minimumScaleFactor(0.7).padding(.top, 6)
                Text(h.target > 1 ? "\(a) of \(Int(h.target)) \(h.unit)" : "Not yet today")
                    .font(WFont.bold(12)).foregroundStyle(WColor.muted).padding(.top, 3)
                Spacer(minLength: 0)
                Button(intent: LogHabitIntent(habitID: h.id)) {
                    Text(h.target > 1 ? "Log one" : "Done it")
                        .font(WFont.heavy(11)).tracking(1.3).textCase(.uppercase).foregroundStyle(WColor.ink)
                        .frame(maxWidth: .infinity).frame(height: 34)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(WColor.lineStrong, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(h.name), log one")
            } else {
                Spacer(minLength: 0)
                Text("Everything's done. He's impressed.").font(WFont.bold(13)).foregroundStyle(WColor.ink).lineLimit(3)
            }
        }
        .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12)
    }
}

// MARK: - pieces

/// One habit: its icon and name, a count for ones with more than one a day, and the square that logs it (or, for
/// Apple Health habits, a tick or a ring).
struct HabitRow: View {
    let habit: Habit
    let entry: DenEntry
    var compact: Bool

    var body: some View {
        let c = entry.ledger.completion(habit, on: entry.day), done = c >= 1
        let a = Int(entry.ledger.amount(habit.id, on: entry.day))
        HStack(spacing: 8) {
            if !compact {
                Image(systemName: habit.symbol).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(done ? WColor.sageText : WColor.muted).frame(width: 16)
            }
            Text(habit.name).font(WFont.bold(13)).foregroundStyle(compact && done ? WColor.sageText : WColor.ink).lineLimit(1)
            Spacer(minLength: 4)
            if habit.source == .tap, habit.target > 1 {
                Text("\(a) of \(Int(habit.target))").font(WFont.bold(11)).monospacedDigit().foregroundStyle(WColor.muted)
            }
            if habit.source == .tap {
                Button(intent: LogHabitIntent(habitID: habit.id)) { TickBox(done: done) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(habit.name), \(done ? "done. Tap to take it back" : habit.target > 1 ? "\(a) of \(Int(habit.target)). Tap to log one" : "not yet. Tap to log")")
            } else {
                Image(systemName: done ? "checkmark" : "circle").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(done ? WColor.sageText : WColor.lineStrong).frame(width: 26)
                    .accessibilityLabel("\(habit.name), \(done ? "done" : "from Apple Health, not yet")")
            }
        }
    }
}

/// The square button: an outline with a plus, or sage with a tick once it's done.
struct TickBox: View {
    let done: Bool
    var body: some View {
        Image(systemName: done ? "checkmark" : "plus")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(done ? WColor.surface : WColor.ink)
            .frame(width: 26, height: 24)
            .background { if done { RoundedRectangle(cornerRadius: 2).fill(WColor.sage).widgetAccentable() } }
            .overlay { if !done { RoundedRectangle(cornerRadius: 2).stroke(WColor.lineStrong, lineWidth: 1) } }
            .contentShape(Rectangle())
    }
}

/// One dot per habit (sage once done) and how many more make a good day.
struct StatusMark: View {
    let entry: DenEntry
    var compact = false
    var body: some View {
        let d = entry.ledger.doneToday(entry.day), need = entry.ledger.goodDayNeed(on: entry.day)
        let rest = entry.ledger.isRestDay(entry.day)
        VStack(alignment: .leading, spacing: 5) {
            Dots(done: d.done, of: d.of, size: compact ? 6 : 7)
            Text(rest ? "A rest day" : need == 0 ? "A good day" : "\(need) more for a good day")
                .font(WFont.bold(compact ? 10 : 10.5)).lineLimit(2)
                .foregroundStyle(need == 0 && !rest ? WColor.sageText : WColor.muted)
                .frame(width: compact ? 72 : 100, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(rest ? "A rest day" : need == 0 ? "A good day. \(d.done) of \(d.of) done" : "\(d.done) of \(d.of) done, \(need) more for a good day")
    }
}

struct Dots: View {
    let done: Int, of: Int
    var size: CGFloat = 7
    var body: some View {
        HStack(spacing: size * 0.55) {
            ForEach(0..<min(of, 8), id: \.self) { i in
                if i < done { Circle().fill(WColor.sage).widgetAccentable().frame(width: size, height: size) }
                else { Circle().strokeBorder(WColor.lineStrong, lineWidth: 1.2).frame(width: size, height: size) }
            }
        }
    }
}

/// The last seven days as dots, today last: filled for a good day, a ring for one habit short, faint for rest.
struct WeekDots: View {
    let entry: DenEntry
    var body: some View {
        HStack {
            ForEach(0..<7, id: \.self) { i in
                let d = entry.day.adding(i - 6), mark = entry.ledger.weekMark(d, today: entry.day)
                VStack(spacing: 5) {
                    Text(d.date().formatted(.dateTime.weekday(.narrow))).font(WFont.heavy(10))
                        .foregroundStyle(d == entry.day ? WColor.ink : WColor.muted)
                    Group {
                        switch mark {
                        case "good": Circle().fill(WColor.sage).widgetAccentable()
                        case "almost": Circle().strokeBorder(WColor.sage, lineWidth: 1.5)
                        case "rest": Circle().strokeBorder(WColor.line, lineWidth: 1.5)
                        case "open": Circle().strokeBorder(WColor.ink, lineWidth: 1.5)
                        default: Circle().strokeBorder(WColor.lineStrong, lineWidth: 1.5)
                        }
                    }
                    .frame(width: 11, height: 11)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("This week: \((0..<7).filter { entry.ledger.weekMark(entry.day.adding($0 - 6), today: entry.day) == "good" }.count) good days")
    }
}

/// Him: the still for this moment, falling back to his mood's still, then his awake one.
struct FoxStill: View {
    let entry: DenEntry
    var body: some View {
        if let img = [entry.still, entry.night ? "w-sleep" : entry.look.mood, entry.look.mood, "awake"].lazy
            .compactMap({ FoxSnapshots.url($0) }).compactMap({ try? Data(contentsOf: $0) }).compactMap({ UIImage(data: $0) }).first {
            Self.fullColor(Image(uiImage: img).resizable()).scaledToFit()     // he stays in colour on a tinted Home Screen
                .accessibilityLabel(entry.night ? "Narmeset, asleep" : "Narmeset")
                .id(entry.still)
                .transition(.asymmetric(insertion: .scale(scale: 0.85, anchor: .bottom).combined(with: .opacity), removal: .opacity))
        } else {
            Image(systemName: "pawprint.fill").font(.largeTitle).foregroundStyle(WColor.coral)
        }
    }
}

extension FoxStill {
    /// Full colour on a Clear or Tinted Home Screen (iOS 18 and later; iOS 17 has no tinting to keep him out of).
    static func fullColor(_ i: Image) -> Image {
        if #available(iOS 18.0, *) { return i.widgetAccentedRenderingMode(.fullColor) }
        return i
    }
}

// MARK: - his room

/// Where things go in each size of room, in that room's own points (scaled to the widget).
struct SceneLayout {
    var plan: CGSize
    var horizon: CGFloat
    var vanish: CGPoint
    var window: CGRect
    /// The full 393 x 290 drawing of his room (floor, rug), scaled and placed so its horizon and his spot line up.
    var roomScale: CGFloat, roomOrigin: CGPoint
    var fox: CGRect
    var things: [(meter: Meter, name: String, frame: CGRect)]
    var status: CGPoint

    static let medium = SceneLayout(plan: CGSize(width: 168, height: 170), horizon: 105, vanish: CGPoint(x: 84, y: 84),
        window: CGRect(x: 118, y: 10, width: 35, height: 36), roomScale: 0.88, roomOrigin: CGPoint(x: -92, y: -64),
        fox: CGRect(x: 18, y: 46, width: 124, height: 124),
        things: [(.energy, "bowl", CGRect(x: -12, y: 106, width: 82, height: 66)), (.spirit, "plant", CGRect(x: 106, y: 96, width: 80, height: 64))],
        status: CGPoint(x: 12, y: 12))
    static let small = SceneLayout(plan: CGSize(width: 170, height: 170), horizon: 103, vanish: CGPoint(x: 85, y: 82),
        window: CGRect(x: 120, y: 10, width: 35, height: 34), roomScale: 0.8, roomOrigin: CGPoint(x: -80, y: -51),
        fox: CGRect(x: 24, y: 20, width: 106, height: 106),
        things: [(.spirit, "plant", CGRect(x: 106, y: 66, width: 72, height: 58))],
        status: CGPoint(x: 12, y: 12))
    static let large = SceneLayout(plan: CGSize(width: 364, height: 178), horizon: 121, vanish: CGPoint(x: 182, y: 92),
        window: CGRect(x: 282, y: 14, width: 48, height: 50), roomScale: 1, roomOrigin: CGPoint(x: -10, y: -71),
        fox: CGRect(x: 106, y: 20, width: 160, height: 160),
        things: [(.rest, "bed", CGRect(x: 0, y: 46, width: 124, height: 99)), (.spirit, "plant", CGRect(x: 266, y: 96, width: 104, height: 84))],
        status: CGPoint(x: 14, y: 14))
}

/// His room, drawn like the den: faint rays and a horizon, the window with the sun (rays round it on a good day)
/// or the moon, the floor and rug as far as they're drawn (the next one pencilled in part-way), the things that go
/// with his habits at their levels, and him. Glass mode keeps only what the wallpaper can't draw.
struct Scene: View {
    @Environment(\.widgetRenderingMode) private var mode
    let entry: DenEntry
    let layout: SceneLayout

    var body: some View {
        let L = layout, glass = mode != .fullColor
        GeometryReader { g in
            let k = min(g.size.width / L.plan.width, g.size.height / L.plan.height)
            ZStack(alignment: .topLeading) {
                if !glass { lines(L).opacity(entry.night ? 0.72 : 1) }
                if !glass { room(L).opacity(entry.night ? 0.72 : 1) }
                ForEach(Array(L.things.enumerated()), id: \.offset) { _, t in
                    if entry.vitals[t.meter] != nil || t.meter == .spirit {
                        Image("den-\(t.name)-\(DenLevel.of(entry.vitals[t.meter] ?? 0.5))").resizable().scaledToFit()
                            .frame(width: t.frame.width, height: t.frame.height)
                            .offset(x: t.frame.minX, y: t.frame.minY)
                            .opacity(entry.night ? 0.72 : 1)
                            .accessibilityHidden(true)
                    }
                }
                FoxStill(entry: entry).frame(width: L.fox.width, height: L.fox.height).offset(x: L.fox.minX, y: L.fox.minY)
                StatusMark(entry: entry).offset(x: L.status.x, y: L.status.y)
            }
            .frame(width: L.plan.width, height: L.plan.height, alignment: .topLeading)
            .scaleEffect(k, anchor: .topLeading)
        }
        .clipped()
    }

    /// Rays, horizon, window, sun or moon.
    private func lines(_ L: SceneLayout) -> some View {
        let good = entry.ledger.isGood(entry.day), w = L.window
        let sun = CGPoint(x: w.minX + w.width * 0.77, y: w.minY + w.height * 0.24), r = w.width * 0.13
        func ink(_ o: Double) -> Color { WColor.ink.opacity(o) }
        return ZStack(alignment: .topLeading) {
            Path { p in
                for end in [CGPoint(x: -20, y: L.plan.height), CGPoint(x: L.plan.width * 0.22, y: L.plan.height), CGPoint(x: L.plan.width * 0.8, y: L.plan.height),
                            CGPoint(x: L.plan.width + 20, y: L.plan.height), CGPoint(x: -20, y: L.plan.height * 0.25), CGPoint(x: L.plan.width + 20, y: L.plan.height * 0.18)] {
                    p.move(to: L.vanish); p.addLine(to: end)
                }
            }.stroke(ink(0.1), lineWidth: 0.7)
            Path { p in
                p.move(to: CGPoint(x: 6, y: L.horizon + 0.5))
                p.addQuadCurve(to: CGPoint(x: L.plan.width - 6, y: L.horizon - 0.2), control: CGPoint(x: L.plan.width / 2, y: L.horizon - 0.4))
            }.stroke(ink(0.28), lineWidth: 0.9)
            Path { p in
                p.addRect(w)
                p.move(to: CGPoint(x: w.midX, y: w.minY - 1)); p.addLine(to: CGPoint(x: w.midX + 0.2, y: w.maxY + 1))
                p.move(to: CGPoint(x: w.minX - 1, y: w.midY)); p.addLine(to: CGPoint(x: w.maxX + 1, y: w.midY + 0.2))
                p.move(to: CGPoint(x: w.minX - 4.5, y: w.maxY + 3.4)); p.addLine(to: CGPoint(x: w.maxX + 4.5, y: w.maxY + 3))
            }.stroke(ink(0.75), style: StrokeStyle(lineWidth: 1.05, lineCap: .round))
            Path(w.insetBy(dx: -1.4, dy: -1.3)).stroke(ink(0.32), lineWidth: 0.8)
            if entry.night {
                Path { p in
                    p.addArc(center: sun, radius: r * 1.25, startAngle: .degrees(60), endAngle: .degrees(300), clockwise: false)
                    p.addArc(center: CGPoint(x: sun.x + r * 0.7, y: sun.y - r * 0.2), radius: r, startAngle: .degrees(280), endAngle: .degrees(80), clockwise: true)
                }.stroke(ink(0.85), lineWidth: 1.1)
            } else {
                Path(ellipseIn: CGRect(x: sun.x - r, y: sun.y - r, width: r * 2, height: r * 2)).stroke(ink(0.85), lineWidth: 1.1)
                if good {
                    Path { p in
                        for i in 0..<8 {
                            let a = Double(i) * .pi / 4
                            p.move(to: CGPoint(x: sun.x + cos(a) * r * 1.45, y: sun.y + sin(a) * r * 1.45))
                            p.addLine(to: CGPoint(x: sun.x + cos(a) * r * 1.9, y: sun.y + sin(a) * r * 1.9))
                        }
                    }.stroke(ink(0.7), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                }
            }
        }
        .frame(width: L.plan.width, height: L.plan.height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    /// The floor and the rug once they're drawn in, and the next of them pencilled in as far as it's got.
    @ViewBuilder private func room(_ L: SceneLayout) -> some View {
        let built = Set(entry.ledger.builtPieces), sketch = entry.ledger.sketch(today: entry.day)
        ZStack(alignment: .topLeading) {
            ForEach([RoomPiece.floorboards, .rug], id: \.self) { p in
                if built.contains(p) {
                    Image("room-\(p.rawValue)").resizable().frame(width: 393, height: 290)
                } else if let s = sketch, s.piece == p, s.drawn > 0, let b = Self.bounds[p] {
                    Image("room-\(p.rawValue)").resizable().frame(width: 393, height: 290).opacity(0.5)
                        .mask(alignment: .topLeading) {
                            Rectangle().frame(width: b.minX + b.width * s.drawn, height: 290)
                        }
                }
            }
        }
        .frame(width: 393, height: 290, alignment: .topLeading)
        .scaleEffect(L.roomScale, anchor: .topLeading)
        .offset(x: L.roomOrigin.x, y: L.roomOrigin.y)
        .accessibilityHidden(true)
    }
    static let bounds: [RoomPiece: CGRect] = [.floorboards: CGRect(x: 0, y: 180, width: 393, height: 74), .rug: CGRect(x: 106, y: 237, width: 185, height: 34)]
}

// MARK: - the Lock Screen

/// His head, drawn simply enough to read at Lock Screen size.
struct FoxHead: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width, r.height) / 24, o = CGPoint(x: r.midX - 12 * s, y: r.midY - 12 * s)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: o.x + x * s, y: o.y + y * s) }
        var path = Path()
        path.move(to: p(4, 3.5)); path.addLine(to: p(9.2, 8.2))
        path.addQuadCurve(to: p(14.8, 8.2), control: p(12, 7.4))
        path.addLine(to: p(20, 3.5)); path.addLine(to: p(19.6, 12))
        path.addQuadCurve(to: p(12, 20.5), control: p(19.2, 18.4))
        path.addQuadCurve(to: p(4.4, 12), control: p(4.8, 18.4))
        path.closeSubpath()
        return path
    }
}
struct FoxGlyph: View {
    var size: CGFloat
    var body: some View {
        ZStack {
            FoxHead().stroke(style: StrokeStyle(lineWidth: size * 0.075, lineJoin: .round))
            HStack(spacing: size * 0.18) { Circle().frame(width: size * 0.08); Circle().frame(width: size * 0.08) }.offset(y: size * 0.04)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct LockRect: View {
    let entry: DenEntry
    var body: some View {
        let d = entry.ledger.doneToday(entry.day), need = entry.ledger.goodDayNeed(on: entry.day)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                FoxGlyph(size: 16)
                Text(need == 0 ? "A good day" : "\(need) more for a good day").font(.system(size: 13, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(spacing: 4) {
                ForEach(0..<min(d.of, 8), id: \.self) { i in
                    if i < d.done { Circle().frame(width: 7, height: 7) } else { Circle().strokeBorder(lineWidth: 1.3).frame(width: 7, height: 7).opacity(0.6) }
                }
            }
            .padding(.leading, 22)
            Text(entry.line).font(.system(size: 11, weight: .semibold)).lineLimit(1).opacity(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Narmeset. \(d.done) of \(d.of) done. \(need == 0 ? "A good day." : "\(need) more for a good day.")")
    }
}

struct LockCircle: View {
    let entry: DenEntry
    var body: some View {
        let d = entry.ledger.doneToday(entry.day), n = max(1, min(d.of, 8))
        ZStack {
            AccessoryWidgetBackground()
            ForEach(0..<n, id: \.self) { i in
                let a = Double(i) / Double(n) * 2 * .pi - .pi / 2
                Group {
                    if i < d.done { Circle().frame(width: 6.5, height: 6.5) } else { Circle().strokeBorder(lineWidth: 1.4).frame(width: 6, height: 6).opacity(0.6) }
                }
                .offset(x: cos(a) * 24, y: sin(a) * 24)
            }
            FoxGlyph(size: 24)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Narmeset, \(d.done) of \(d.of) done")
    }
}

// MARK: - look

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
    static func heavy(_ s: CGFloat) -> Font { .custom("Manrope-ExtraBold", size: s) }
}

/// The fox stills the app saves in the app group (FoxView.swift's FoxSnapshots, same file names).
enum FoxSnapshots {
    static func url(_ mood: String) -> URL? {
        guard let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)?
            .appendingPathComponent("fox-\(mood).png"), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }
}
