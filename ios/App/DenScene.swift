import SwiftUI
import FoxBuddyKit

/// His den: Narmeset in the middle, and one thing for each vital, drawn at its level. Energy is his food
/// bowl, Rest his bed, Spirit his plant, Focus his desk (only there once a habit feeds Focus).
struct DenScene: View {
    @EnvironmentObject var den: DenModel

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                Room(night: den.look.mood == "night")
                thing(.rest, "bed", width: w * 0.40, at: CGPoint(x: w * 0.22, y: h * 0.70))
                thing(.focus, "desk", width: w * 0.40, at: CGPoint(x: w * 0.80, y: h * 0.70))
                FoxView(mood: den.look.mood, clip: den.celebrate) { web in FoxSnapshots.saveIfNeeded(from: web) }
                    .frame(width: w * 0.62, height: w * 0.62)
                    .position(x: w * 0.5, y: h - w * 0.31 - 4)
                    .contentShape(Rectangle())
                    .onTapGesture { den.poke() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint("Tap to play")
                thing(.energy, "bowl", width: w * 0.27, at: CGPoint(x: w * 0.15, y: h * 0.96))
                thing(.spirit, "plant", width: w * 0.24, at: CGPoint(x: w * 0.87, y: h * 0.96))
            }
        }
        .aspectRatio(1.15, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// `at` is where the drawing's bottom centre stands.
    @ViewBuilder
    private func thing(_ m: Meter, _ name: String, width: CGFloat, at p: CGPoint) -> some View {
        if let v = den.vitals[m] {
            let level = DenLevel.of(v)
            Image("den-\(name)-\(level)")
                .resizable().scaledToFit()
                .frame(width: width)
                .id(level)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .animation(.easeInOut(duration: 0.5), value: level)
                .position(x: p.x, y: p.y - width * 0.4)
                .accessibilityLabel(Self.describe(m, level))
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

/// The room: a back wall, a floor, and a round window with the sun or the moon.
struct Room: View {
    var night: Bool
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(red: 0.13, green: 0.17, blue: 0.22), Color(red: 0.17, green: 0.21, blue: 0.26)],
                               startPoint: .top, endPoint: .bottom)
                // the floor, with the line where it meets the wall
                Path { p in p.addRect(CGRect(x: 0, y: h * 0.62, width: w, height: h * 0.38)) }
                    .fill(LinearGradient(colors: [Color(red: 0.27, green: 0.21, blue: 0.19), Color(red: 0.21, green: 0.16, blue: 0.15)],
                                         startPoint: .top, endPoint: .bottom))
                Path { p in p.move(to: CGPoint(x: 0, y: h * 0.62)); p.addLine(to: CGPoint(x: w, y: h * 0.62)) }
                    .stroke(Color(red: 1, green: 0.95, blue: 0.86).opacity(0.18), lineWidth: 2)
                // a rug under him
                Ellipse().fill(Color.foxOrange.opacity(0.16))
                    .frame(width: w * 0.62, height: h * 0.10)
                    .position(x: w * 0.5, y: h * 0.93)
                // the window
                ZStack {
                    Circle().fill(night ? Color(red: 0.08, green: 0.10, blue: 0.20) : Color(red: 0.55, green: 0.75, blue: 0.95))
                    if night {
                        Image(systemName: "moon.fill").font(.system(size: w * 0.05)).foregroundStyle(Color(red: 1, green: 0.85, blue: 0.4))
                    } else {
                        Circle().fill(Color(red: 1, green: 0.85, blue: 0.4)).frame(width: w * 0.06).offset(x: w * 0.025, y: -w * 0.02)
                    }
                    Circle().stroke(Color(red: 1, green: 0.95, blue: 0.86), lineWidth: 3)
                    Path { p in p.move(to: CGPoint(x: w * 0.08, y: 0)); p.addLine(to: CGPoint(x: w * 0.08, y: w * 0.16)) }
                        .stroke(Color(red: 1, green: 0.95, blue: 0.86).opacity(0.8), lineWidth: 2)
                        .frame(width: w * 0.16, height: w * 0.16)
                }
                .frame(width: w * 0.16, height: w * 0.16)
                .position(x: w * 0.5, y: h * 0.17)
                .accessibilityHidden(true)
            }
        }
    }
}
