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
                Construction(k: k, horizon: Self.horizon * k, night: den.look.mood == "night")
                RoomLayers(pieces: den.built, size: g.size)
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
                } else {
                    Circle().stroke(Color.fgInk.opacity(0.8), lineWidth: 1.1).frame(width: w * 0.28)
                        .position(x: w * 0.75, y: h * 0.26)
                }
            }
        }
    }
}
