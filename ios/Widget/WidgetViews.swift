import SwiftUI
import WidgetKit
import FoxBuddyKit

// The widget's views, built into the widget and (for a debug preview, -demoWidget) into the app.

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
        VStack(alignment: .leading, spacing: 8) {
            RoomPanel(entry: entry, layout: .small, words: false)
            Text(entry.line)
                .font(WFont.bold(12)).foregroundStyle(WColor.ink).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
        }
    }
}

/// The main one: his room in a frame on the left, his line and three habits to tick on the right.
struct MediumView: View {
    let entry: DenEntry
    var body: some View {
        HStack(spacing: 14) {
            RoomPanel(entry: entry, layout: .medium).aspectRatio(SceneLayout.medium.plan.width / SceneLayout.medium.plan.height, contentMode: .fit)
            VStack(alignment: .leading, spacing: 6) {
                Text(entry.line)
                    .font(WFont.bold(14)).foregroundStyle(WColor.ink).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                Spacer(minLength: 0)
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, h in
                        if i > 0 { Rectangle().fill(WColor.line).frame(height: 1) }
                        WidgetHabitRow(habit: h, entry: entry, compact: false).frame(height: 27)
                    }
                }
            }
        }
    }
    /// Three habits: the ones you tap first, in your order, then Apple Health ones to fill the space.
    private var rows: [Habit] {
        let hs = entry.ledger.activeHabits
        return Array((hs.filter { $0.source == .tap } + hs.filter { $0.source != .tap }).prefix(3))
    }
}

/// His room in a frame, his line, the week as dots, and every habit. The room takes whatever height is left.
struct LargeView: View {
    let entry: DenEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoomPanel(entry: entry, layout: .large).frame(maxHeight: .infinity)
            Text(entry.line).font(WFont.bold(15)).foregroundStyle(WColor.ink).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
            WeekDots(entry: entry)
            VStack(spacing: 0) {
                Rectangle().fill(WColor.ink).frame(height: 1.5)
                let hs = Array(entry.ledger.activeHabits.prefix(6))
                ForEach(0..<((hs.count + 1) / 2), id: \.self) { row in
                    HStack(spacing: 14) {
                        ForEach([row * 2, row * 2 + 1], id: \.self) { i in
                            VStack(spacing: 0) {
                                if i < hs.count { WidgetHabitRow(habit: hs[i], entry: entry, compact: true).frame(height: 31) } else { Color.clear.frame(height: 31) }
                                if row < (hs.count + 1) / 2 - 1 { Rectangle().fill(WColor.line).frame(height: 1) }
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
        }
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
                FoxStill(entry: entry).frame(width: 64, height: 64).padding(.top, -8).padding(.trailing, -6)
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
    }
}

// MARK: - pieces

/// One habit: its icon and name, a count for ones with more than one a day, and the square that logs it (or, for
/// Apple Health habits, a tick or a ring).
struct WidgetHabitRow: View {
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
    @Environment(\.widgetRenderingMode) private var mode
    let done: Bool
    var body: some View {
        let tinted = mode != .fullColor
        Image(systemName: done ? "checkmark" : "plus")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(done && !tinted ? WColor.surface : WColor.ink)
            .widgetAccentable(done && tinted)
            .frame(width: 26, height: 24)
            .background { if done && !tinted { RoundedRectangle(cornerRadius: 2).fill(WColor.sage) } }
            .overlay {
                if !done || tinted {
                    RoundedRectangle(cornerRadius: 2).stroke(tinted ? WColor.ink.opacity(done ? 0.9 : 0.45) : WColor.lineStrong, lineWidth: done && tinted ? 1.5 : 1)
                }
            }
            .contentShape(Rectangle())
    }
}

/// One dot per habit (sage once done) and how many more make a good day.
struct StatusMark: View {
    let entry: DenEntry
    var compact = false
    var words = true
    var body: some View {
        let d = entry.ledger.doneToday(entry.day), need = entry.ledger.goodDayNeed(on: entry.day)
        let rest = entry.ledger.isRestDay(entry.day)
        VStack(alignment: .leading, spacing: 5) {
            Dots(done: d.done, of: d.of, size: compact ? 6 : 7)
            if words { Text(rest ? "A rest day" : need == 0 ? "A good day" : "\(need) more for a good day")
                .font(WFont.bold(compact ? 10 : 10.5)).lineLimit(2)
                .foregroundStyle(need == 0 && !rest ? WColor.sageText : WColor.muted)
                .frame(width: compact ? 72 : 74, alignment: .leading) }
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
            .compactMap({ WidgetStills.url($0) }).compactMap({ try? Data(contentsOf: $0) }).compactMap({ UIImage(data: $0) }).first {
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
    @ViewBuilder static func fullColor(_ i: Image) -> some View {
        if #available(iOS 18.0, *) { i.widgetAccentedRenderingMode(.fullColor) } else { i }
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
    /// Which parts of the room fit in this size (the small one's rug would run under his line).
    var pieces: [RoomPiece] = [.floorboards, .rug]

    static let medium = SceneLayout(plan: CGSize(width: 132, height: 138), horizon: 92, vanish: CGPoint(x: 66, y: 74),
        window: CGRect(x: 90, y: 12, width: 28, height: 28), roomScale: 0.62, roomOrigin: CGPoint(x: -56, y: -27),
        fox: CGRect(x: 16, y: 32, width: 102, height: 102),
        things: [(.energy, "bowl", CGRect(x: 2, y: 100, width: 44, height: 35)), (.spirit, "plant", CGRect(x: 86, y: 82, width: 46, height: 37))],
        status: CGPoint(x: 9, y: 9))
    static let small = SceneLayout(plan: CGSize(width: 138, height: 100), horizon: 70, vanish: CGPoint(x: 69, y: 54),
        window: CGRect(x: 98, y: 9, width: 26, height: 26), roomScale: 0.5, roomOrigin: CGPoint(x: -30, y: -26),
        fox: CGRect(x: 24, y: 6, width: 90, height: 90),
        things: [(.spirit, "plant", CGRect(x: 92, y: 50, width: 42, height: 34))],
        status: CGPoint(x: 9, y: 9), pieces: [.floorboards])
    static let large = SceneLayout(plan: CGSize(width: 332, height: 146), horizon: 102, vanish: CGPoint(x: 166, y: 78),
        window: CGRect(x: 262, y: 12, width: 40, height: 40), roomScale: 0.82, roomOrigin: CGPoint(x: 11, y: -55),
        fox: CGRect(x: 104, y: 8, width: 132, height: 132),
        things: [(.rest, "bed", CGRect(x: 8, y: 44, width: 100, height: 80)), (.spirit, "plant", CGRect(x: 250, y: 80, width: 66, height: 53))],
        status: CGPoint(x: 10, y: 10))
}

/// His room as a framed sketch: a darker inset with rounded corners, the room inside it at whatever size fits, and
/// the dots in its corner. Framed, it reads as a picture of his corner on the Home Screen rather than a second room
/// competing with the wallpaper.
struct RoomPanel: View {
    @Environment(\.widgetRenderingMode) private var mode
    let entry: DenEntry
    let layout: SceneLayout
    var words = true
    var body: some View {
        ZStack(alignment: .topLeading) {
            if mode == .fullColor { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(WColor.sunk) }
            RoomScene(entry: entry, layout: layout)
            StatusMark(entry: entry, compact: !words, words: words).padding(.leading, layout.status.x).padding(.top, layout.status.y)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(mode == .fullColor ? WColor.line : WColor.ink.opacity(0.35), lineWidth: 1))
    }
}

/// His room, drawn like the den: faint rays and a horizon, the window with the sun (rays round it on a good day)
/// or the moon, the floor and rug as far as they're drawn (the next one pencilled in part-way), the things that go
/// with his habits at their levels, and him.
struct RoomScene: View {
    let entry: DenEntry
    let layout: SceneLayout

    var body: some View {
        let L = layout
        GeometryReader { g in
            let k = min(g.size.width / L.plan.width, g.size.height / L.plan.height)
            ZStack(alignment: .topLeading) {
                lines(L).opacity(entry.night ? 0.72 : 1)
                room(L).opacity(entry.night ? 0.72 : 1)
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
            }
            .frame(width: L.plan.width, height: L.plan.height, alignment: .topLeading)
            .scaleEffect(k, anchor: .topLeading)
            .offset(x: (g.size.width - L.plan.width * k) / 2, y: g.size.height - L.plan.height * k)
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
            ForEach(L.pieces, id: \.self) { p in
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
    // the room's colours follow the tint chosen in the app (shared through the app group)
    private static func hex(_ h: UInt32) -> Color {
        Color(red: Double((h >> 16) & 0xFF) / 255, green: Double((h >> 8) & 0xFF) / 255, blue: Double(h & 0xFF) / 255)
    }
    static var surface: Color { hex(DenTint.current.palette.surface) }
    static var sunk: Color { hex(DenTint.current.palette.sunk) }
    static let ink = Color(red: 0.957, green: 0.929, blue: 0.886)
    static var muted: Color { hex(DenTint.current.palette.muted) }
    static var line: Color { hex(DenTint.current.palette.line) }
    static var lineStrong: Color { hex(DenTint.current.palette.lineStrong) }
    static let sage = Color(red: 0.498, green: 0.639, blue: 0.569)
    static let sageText = Color(red: 0.655, green: 0.788, blue: 0.714)
    static let coral = Color(red: 1, green: 0.463, blue: 0.341)
}

enum WFont {
    static func bold(_ s: CGFloat) -> Font { .custom("Manrope-Bold", size: s) }
    static func semibold(_ s: CGFloat) -> Font { .custom("Manrope-SemiBold", size: s) }
    static func heavy(_ s: CGFloat) -> Font { .custom("Manrope-ExtraBold", size: s) }
}

/// The fox stills the app saves in the app group (FoxView.swift's FoxSnapshots writes them, same file names).
enum WidgetStills {
    static func url(_ mood: String) -> URL? {
        guard let u = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: FoxBuddy.appGroup)?
            .appendingPathComponent("fox-\(mood).png"), FileManager.default.fileExists(atPath: u.path) else { return nil }
        return u
    }
}
