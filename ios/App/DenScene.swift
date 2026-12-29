import SwiftUI
import FoxBuddyKit

/// Where each den thing's middle is, in the den screen's coordinates, so a spark knows where to fly.
struct DenPoints: PreferenceKey {
    static var defaultValue: [Meter: CGPoint] = [:]
    static func reduce(value: inout [Meter: CGPoint], nextValue: () -> [Meter: CGPoint]) { value.merge(nextValue()) { $1 } }
}

/// His den: Narmeset in the middle and one thing for each vital, drawn at its level. Energy is his food bowl,
/// Rest his bed, Spirit his plant, Focus his desk (only there once a habit feeds Focus). Laid out on a
/// 393-point-wide plan and scaled to the screen.
struct DenScene: View {
    @EnvironmentObject var den: DenModel
    var bump: Meter? = nil

    private static let plan = CGSize(width: 393, height: 326)
    private static let floorY: CGFloat = 132
    /// Bottom-middle of each drawing on the plan, and its width.
    private static let spots: [Meter: (name: String, x: CGFloat, bottom: CGFloat, width: CGFloat)] = [
        .rest: ("bed", 70, 212, 140),
        .focus: ("desk", 326, 200, 132),
        .energy: ("bowl", 68, 282, 94),
        .spirit: ("plant", 330, 266, 86),
    ]

    var body: some View {
        GeometryReader { g in
            let k = g.size.width / Self.plan.width
            let origin = g.frame(in: .named("den")).origin
            ZStack(alignment: .topLeading) {
                Room(k: k, floorY: Self.floorY * k, night: den.look.mood == "night")
                ForEach([Meter.rest, .focus], id: \.self) { thing($0, k) }
                FoxView(mood: den.look.mood, clip: den.celebrate) { web in FoxSnapshots.saveIfNeeded(from: web) }
                    .frame(width: 190 * k, height: 190 * k)
                    .position(x: 196 * k, y: (250 - 95) * k)
                    .contentShape(Circle())
                    .onTapGesture { den.poke() }
                    .accessibilityLabel("Narmeset")
                    .accessibilityHint("Tap to play")
                    .accessibilityAddTraits(.isButton)
                ForEach([Meter.energy, .spirit], id: \.self) { thing($0, k) }
                Bubble(text: den.look.line)
                    .frame(maxWidth: 176 * k, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .position(x: (24 + 88) * k, y: 38 * k)
                meters(k)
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
                .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .opacity))
                .scaleEffect(bump == m ? 1.12 : 1, anchor: .bottom)
                .position(x: s.x * k, y: (s.bottom - s.width * 0.4) * k)
                .animation(.spring(response: 0.5, dampingFraction: 0.6), value: level)
                .accessibilityLabel(Self.describe(m, level))
        }
    }

    /// A small bar for each vital, under his things.
    private func meters(_ k: CGFloat) -> some View {
        let order: [(Meter, CGFloat)] = [(.energy, 52), (.rest, 128), (.focus, 268), (.spirit, 342)]
        return ForEach(order, id: \.0) { m, x in
            if let v = den.vitals[m] {
                VStack(spacing: 5) {
                    Text(m.title).font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.cream.opacity(0.85))
                    Capsule().fill(Color.cream.opacity(0.14)).frame(width: 38, height: 4)
                        .overlay(alignment: .leading) {
                            Capsule().fill(Color.meter(m)).frame(width: 38 * v, height: 4)
                                .animation(.easeOut(duration: 0.6), value: v)
                        }
                }
                .position(x: x * k, y: 306 * k)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(m.title), \(Int((v * 100).rounded())) percent")
            }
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
        case (.rest, _): return "Bed, fluffed up, pillow and blanket. Rest full."
        case (.spirit, 0): return "Plant, wilting. Spirit low."
        case (.spirit, 1): return "Plant, a small sprout. Spirit so-so."
        case (.spirit, 2): return "Plant, leafy. Spirit good."
        case (.spirit, _): return "Plant, in bloom. Spirit full."
        case (.focus, 0): return "Desk, a mess. Focus low."
        case (.focus, 1): return "Desk, a bit cluttered. Focus so-so."
        case (.focus, 2): return "Desk, tidy. Focus good."
        case (.focus, _): return "Desk, tidy with the lamp on. Focus full."
        }
    }
}

/// What he's saying, in a speech bubble with its tail pointing down at him.
struct Bubble: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(Color.ink)
            .padding(.horizontal, 13).padding(.vertical, 9)
            .background(Color.cream, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                Triangle().fill(Color.cream).frame(width: 16, height: 9).offset(x: -26, y: 8)
            }
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.3), value: text)
            .accessibilityLabel("Narmeset says: \(text)")
            .opacity(text.isEmpty ? 0 : 1)
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX * 0.7, y: r.maxY)); p.closeSubpath() }
    }
}

/// The room: the wall, the floor with faint drawn perspective lines, a rug, and a round window with the sun
/// or the moon.
struct Room: View {
    var k: CGFloat
    var floorY: CGFloat
    var night: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color.denWall, Color.denWallLow], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: floorY / h))
                LinearGradient(colors: [Color.denFloor, Color.denFloorDeep], startPoint: .top, endPoint: .bottom)
                    .frame(height: h - floorY + 24).offset(y: floorY)
                // sketched perspective: boards running back to a point behind him, and two cross lines
                Path { p in
                    let vp = CGPoint(x: w / 2, y: floorY - 190 * k)
                    for x in stride(from: -316.0, through: 712, by: 112) {
                        let end = CGPoint(x: CGFloat(x) * k, y: h + 24)
                        let t = (floorY - vp.y) / (end.y - vp.y)
                        p.move(to: CGPoint(x: vp.x + (end.x - vp.x) * t, y: floorY)); p.addLine(to: end)
                    }
                    for y in [floorY + 42 * k, floorY + 104 * k] { p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y)) }
                }
                .stroke(Color.cream.opacity(0.06), lineWidth: 1)
                Path { p in p.move(to: CGPoint(x: 0, y: floorY)); p.addLine(to: CGPoint(x: w, y: floorY)) }
                    .stroke(Color.cream.opacity(0.14), lineWidth: 1.5)
                Ellipse().fill(Color.foxOrange.opacity(0.14))
                    .frame(width: 230 * k, height: 30 * k)
                    .position(x: w / 2, y: 248 * k)
                window.frame(width: 54 * k, height: 54 * k).position(x: 334 * k, y: 40 * k)
            }
        }
        .accessibilityHidden(true)
    }

    private var window: some View {
        GeometryReader { g in
            let s = g.size.width
            ZStack {
                Circle().fill(night ? Color(red: 0.08, green: 0.10, blue: 0.22) : Color(red: 0.55, green: 0.75, blue: 0.95))
                if night {
                    Image(systemName: "moon.fill").font(.system(size: s * 0.34)).foregroundStyle(Color(red: 1, green: 0.85, blue: 0.4))
                        .offset(x: s * 0.12, y: -s * 0.08)
                } else {
                    Circle().fill(Color(red: 1, green: 0.85, blue: 0.4)).frame(width: s * 0.36).offset(x: s * 0.14, y: -s * 0.1)
                }
                Rectangle().fill(Color.cream.opacity(0.85)).frame(width: 2)
                Circle().stroke(Color.cream, lineWidth: 3)
            }
            .clipShape(Circle())
        }
    }
}
