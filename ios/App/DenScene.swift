import SwiftUI
import UIKit
import FoxBuddyKit

/// Where each den thing's middle is, in the den screen's coordinates, so the dot knows where to fly.
struct DenPoints: PreferenceKey {
    static var defaultValue: [Meter: CGPoint] = [:]
    static func reduce(value: inout [Meter: CGPoint], nextValue: () -> [Meter: CGPoint]) { value.merge(nextValue()) { $1 } }
}

/// His den, drawn like an architect's sketch straight on the page: a horizon, faint rays to one vanishing
/// point behind him, a window, and one pencil-drawn thing for each vital at its level. Energy is his food
/// bowl, Rest his bed, Spirit his plant, Focus his desk (only there once a habit feeds Focus). He's the one
/// thing in colour. Laid out on a 393-point-wide plan and scaled to the screen.
struct DenScene: View {
    @EnvironmentObject var den: DenModel
    var bump: Meter? = nil

    static let plan = CGSize(width: 393, height: 290)
    static let horizon: CGFloat = 192
    /// Bottom-middle of each drawing on the plan, and its width.
    static let spots: [Meter: (name: String, x: CGFloat, bottom: CGFloat, width: CGFloat)] = [
        .rest: ("bed", 82, 198, 146),
        .focus: ("desk", 314, 198, 138),
        .energy: ("bowl", 70, 276, 104),
        .spirit: ("plant", 330, 272, 84),
    ]

    var body: some View {
        GeometryReader { g in
            let k = g.size.width / Self.plan.width
            let origin = g.frame(in: .named("den")).origin
            ZStack(alignment: .topLeading) {
                Construction(k: k, horizon: Self.horizon * k, night: den.look.mood == "night", good: den.ledger.isGood(den.today))
                RoomLayers(pieces: den.built, size: g.size)
                if let s = den.ledger.sketch(today: den.today) { SketchInProgress(piece: s.piece, drawn: s.drawn, size: g.size) }
                ForEach([Meter.rest, .focus], id: \.self) { thing($0, k) }
                FoxView(mood: den.look.mood, clip: den.celebrate) { web in FoxSnapshots.saveIfNeeded(from: web) }
                    .frame(width: 176 * k, height: 176 * k)
                    // Taps land on a clear layer over him (a web view would keep them for itself), read in his own
                    // square so a tap's spot maps onto his drawing, before he's placed in the room.
                    .overlay {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .local) { at in den.poke(at: at, in: CGSize(width: 176 * k, height: 176 * k)) }
                            .onLongPressGesture(minimumDuration: 0.45) { den.scratch() }
                    }
                    .accessibilityLabel("Narmeset")
                    .accessibilityHint("Tap to play. Touch and hold to scratch him.")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "Scratch him") { den.scratch() }
                    .position(x: 196 * k, y: (266 - 88) * k)
                ForEach([Meter.energy, .spirit], id: \.self) { thing($0, k) }
                if den.findShown { FindDrawing(find: den.find, k: k).allowsHitTesting(false).transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottom))) }
            }
            .preference(key: DenPoints.self, value: Dictionary(uniqueKeysWithValues: Self.spots.compactMap { m, s in
                den.vitals[m] == nil ? nil : (m, CGPoint(x: origin.x + s.x * k, y: origin.y + (s.bottom - s.width * 0.4) * k))
            }))
        }
        .aspectRatio(Self.plan.width / Self.plan.height, contentMode: .fit)
    }

    @ViewBuilder
    private func thing(_ m: Meter, _ k: CGFloat) -> some View {
        if let v = den.vitals[m], let s = Self.spots[m] {
            let level = DenLevel.of(v)
            Image("den-\(s.name)-\(level)")
                .resizable().scaledToFit()
                .frame(width: s.width * k)
                .id(level)
                .transition(.opacity)
                .scaleEffect(bump == m ? 1.08 : 1, anchor: .bottom)
                // tap it for what it means and the weeks behind it (read in its own frame, before it's placed)
                .contentShape(Rectangle())
                .onTapGesture { den.object = m }
                .accessibilityLabel(Self.describe(m, level))
                .accessibilityHint("Shows the habits behind it")
                .accessibilityAddTraits(.isButton)
                .position(x: s.x * k, y: (s.bottom - s.width * 0.4) * k)
                .animation(.easeInOut(duration: 0.6), value: level)
        }
    }

    static func describe(_ m: Meter, _ level: Int) -> String {
        switch (m, level) {
        case (.energy, 0): return "Food bowl, empty. Energy low."
        case (.energy, 1): return "Food bowl, a few bites left. Energy so-so."
        case (.energy, 2): return "Food bowl, half full. Energy good."
        case (.energy, _): return "Food bowl, heaped with an apple on top. Energy full."
        case (.rest, 0): return "Bed, squashed flat. Rest low."
        case (.rest, 1): return "Bed, a bit lumpy. Rest so-so."
        case (.rest, 2): return "Bed, plump with a blanket. Rest good."
        case (.rest, _): return "Bed, plump, with a pillow and blanket. Rest full."
        case (.spirit, 0): return "Plant, wilting. Spirit low."
        case (.spirit, 1): return "Plant, a small sprout. Spirit so-so."
        case (.spirit, 2): return "Plant, leafy, with a bud. Spirit good."
        case (.spirit, _): return "Plant, in bloom. Spirit full."
        case (.focus, 0): return "Desk, a mess. Focus low."
        case (.focus, 1): return "Desk, a bit cluttered. Focus so-so."
        case (.focus, 2): return "Desk, tidy. Focus good."
        case (.focus, _): return "Desk, tidy with the lamp on. Focus full."
        }
    }
}

/// Today's find, where it belongs: on the desk, on the floor in front of him, or in the window.
struct FindDrawing: View {
    var find: Find
    var k: CGFloat
    var body: some View {
        let (x, bottom, w): (CGFloat, CGFloat, CGFloat) = {
            switch find.spot {
            case .desk: return (314, 152, 26)
            case .floor: return (156, 288, 30)
            case .window: return (322, 90, 56)
            }
        }()
        Image("find-\(find.id)").resizable().scaledToFit()
            .frame(width: w * k, height: w * k)
            .position(x: x * k, y: (bottom - w / 2) * k)
            .accessibilityLabel(find.line)
    }
}

/// The parts of his room drawn in so far, each a full-plan pencil layer.
struct RoomLayers: View {
    var pieces: [RoomPiece]
    var size: CGSize
    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(pieces.filter { $0 != .titleBlock }, id: \.self) { p in
                Image("room-\(p.rawValue)").resizable().frame(width: size.width, height: size.height)
                    .transition(.opacity.animation(.easeIn(duration: 1.2)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The next piece of his room, part-drawn: paler than the finished ones, pencilled in a column at a time from
/// the left, a little more with every log. It's finished properly (and goes full strength) once it's earned.
struct SketchInProgress: View {
    var piece: RoomPiece
    var drawn: Double
    var size: CGSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Where each piece sits on the 393 x 290 plan (measured from its drawing, with a little room around it).
    static let bounds: [RoomPiece: CGRect] = [
        .floorboards: CGRect(x: 0, y: 180, width: 393, height: 74),
        .frame: CGRect(x: 29, y: 13, width: 77, height: 66),
        .rug: CGRect(x: 106, y: 237, width: 185, height: 34),
        .curtains: CGRect(x: 268, y: 8, width: 109, height: 101),
        .shelf: CGRect(x: 134, y: 28, width: 107, height: 54),
        .lamp: CGRect(x: 240, y: 0, width: 44, height: 67),
        .sillPlant: CGRect(x: 328, y: 67, width: 27, height: 34),
        .tree: CGRect(x: 292, y: 42, width: 29, height: 52),
        .picture: CGRect(x: 42, y: 35, width: 51, height: 30),
        .scarf: CGRect(x: 101, y: 23, width: 30, height: 72),
    ]

    var body: some View {
        if let r = Self.bounds[piece], drawn > 0 {
            let k = size.width / DenScene.plan.width
            Image("room-\(piece.rawValue)").resizable().frame(width: size.width, height: size.height)
                .opacity(0.5)
                .mask {
                    Hatch(rect: CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k), step: 7 * k, drawn: drawn)
                        .stroke(style: StrokeStyle(lineWidth: 11 * k, lineCap: .round, lineJoin: .round))
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 1.4), value: drawn)
                .accessibilityHidden(true)
        }
    }
}

/// A pencil's path over a rectangle: up and down in narrow columns, left to right, cut off at `drawn` (0...1).
struct Hatch: Shape {
    var rect: CGRect
    var step: CGFloat
    var drawn: Double
    var animatableData: Double { get { drawn } set { drawn = newValue } }

    func path(in _: CGRect) -> Path {
        var p = Path()
        // a zigzag, top to bottom and back, half a step along each time: with a wide pen it fills the rectangle
        let m = max(2, Int((rect.width / max(step * 0.5, 0.5)).rounded(.up)))
        for i in 0...m {
            let pt = CGPoint(x: min(rect.maxX, rect.minX + CGFloat(i) * step * 0.5), y: i % 2 == 0 ? rect.minY : rect.maxY)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p.trimmedPath(from: 0, to: max(0, min(1, drawn)))
    }
}

/// A month's den, still, for the sketchbook: the room as built by then, his things at their month-end
/// levels, and him in the middle (the saved still, if there is one yet).
struct SketchRoom: View {
    var page: SketchPage
    var body: some View {
        GeometryReader { g in
            let k = g.size.width / DenScene.plan.width
            ZStack(alignment: .topLeading) {
                Construction(k: k, horizon: DenScene.horizon * k, night: false)
                RoomLayers(pieces: page.built, size: g.size)
                ForEach([Meter.rest, .focus, .energy, .spirit], id: \.self) { m in
                    if let v = page.vitals[m], let s = DenScene.spots[m] {
                        Image("den-\(s.name)-\(DenLevel.of(v))").resizable().scaledToFit()
                            .frame(width: s.width * k)
                            .position(x: s.x * k, y: (s.bottom - s.width * 0.4) * k)
                            .zIndex(m == .energy || m == .spirit ? 2 : 0)
                    }
                }
                if let url = FoxSnapshots.url("awake"), let img = UIImage(contentsOfFile: url.path) {
                    Image(uiImage: img).resizable().scaledToFit()
                        .frame(width: 176 * k, height: 176 * k)
                        .position(x: 196 * k, y: (266 - 88) * k)
                        .zIndex(1)
                }
            }
        }
        .aspectRatio(DenScene.plan.width / DenScene.plan.height, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The den at the end of the month, with \(page.built.count) of \(RoomPiece.allCases.count) parts of the room drawn in")
    }
}

/// The sketch's construction: the horizon, faint rays to a point behind him, and a pencil window with the
/// sun (or the moon) in outline.
struct Construction: View {
    var k: CGFloat
    var horizon: CGFloat
    var night: Bool
    /// Today's already a good day: a few pencil rays round the sun (or a star by the moon).
    var good = false

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let vp = CGPoint(x: w / 2, y: horizon - 44 * k)
            ZStack(alignment: .topLeading) {
                Path { p in
                    for end in [CGPoint(x: -40 * k, y: h), CGPoint(x: 96 * k, y: h), CGPoint(x: 300 * k, y: h), CGPoint(x: 433 * k, y: h),
                                CGPoint(x: -40 * k, y: 70 * k), CGPoint(x: 433 * k, y: 60 * k)] {
                        p.move(to: vp); p.addLine(to: end)
                    }
                }
                .stroke(Color.fgInk.opacity(0.09), lineWidth: 0.7)
                Path { p in p.move(to: CGPoint(x: 8 * k, y: horizon)); p.addLine(to: CGPoint(x: w - 8 * k, y: horizon - 1)) }
                    .stroke(Color.fgInk.opacity(0.24), lineWidth: 0.8)
                window.frame(width: 62 * k, height: 70 * k).position(x: 322 * k, y: 56 * k)
            }
        }
        .accessibilityHidden(true)
        .animation(.easeOut(duration: 1.2), value: good)
    }

    private var window: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.addRect(CGRect(x: 0, y: 0, width: w, height: h))
                    p.move(to: CGPoint(x: w / 2, y: 0)); p.addLine(to: CGPoint(x: w / 2, y: h))
                    p.move(to: CGPoint(x: 0, y: h / 2)); p.addLine(to: CGPoint(x: w, y: h / 2))
                    p.move(to: CGPoint(x: -6, y: h + 3)); p.addLine(to: CGPoint(x: w + 6, y: h + 3))    // the sill
                }
                .stroke(Color.fgInk.opacity(0.7), lineWidth: 1.1)
                Path { p in p.addRect(CGRect(x: -1.5, y: -1, width: w + 3, height: h + 2)) }
                    .stroke(Color.fgInk.opacity(0.35), lineWidth: 0.9)
                if night {
                    Image(systemName: "moon").font(.system(size: w * 0.24, weight: .light)).foregroundStyle(Color.fgInk.opacity(0.8))
                        .position(x: w * 0.75, y: h * 0.26)
                    Image(systemName: "sparkle").font(.system(size: w * 0.11, weight: .light)).foregroundStyle(Color.fgInk.opacity(0.75))
                        .position(x: w * 0.3, y: h * 0.18)
                        .opacity(good ? 1 : 0).scaleEffect(good ? 1 : 0.4)
                } else {
                    Circle().stroke(Color.fgInk.opacity(0.8), lineWidth: 1.1).frame(width: w * 0.28)
                        .position(x: w * 0.75, y: h * 0.26)
                    Path { p in
                        let c = CGPoint(x: w * 0.75, y: h * 0.26), r0 = w * 0.19, r1 = w * 0.26
                        for i in 0..<8 {
                            let a = Double(i) * .pi / 4 + 0.2
                            p.move(to: CGPoint(x: c.x + cos(a) * r0, y: c.y + sin(a) * r0))
                            p.addLine(to: CGPoint(x: c.x + cos(a) * r1, y: c.y + sin(a) * r1))
                        }
                    }
                    .trim(from: 0, to: good ? 1 : 0)
                    .stroke(Color.fgInk.opacity(0.7), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                }
            }
        }
    }
}
