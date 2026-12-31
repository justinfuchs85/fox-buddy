import SwiftUI
import UIKit
import FoxBuddyKit

// Foxglove, Justin's design system, in its dark theme: Fox blue page, cream ink, one coral thing per view
// (here that's him), sage for healthy progress, Manrope throughout, square drafted edges on what you press.

/// The den colour the app is drawn in right now (DenModel sets it when you pick another).
enum Theme {
    static var tint: DenTint = {
        #if DEBUG
        let a = ProcessInfo.processInfo.arguments   // -demoTint rose, for screenshots
        if let i = a.firstIndex(of: "-demoTint"), i + 1 < a.count, let t = DenTint(rawValue: a[i + 1]) { return t }
        #endif
        return DenTint.current
    }()
    static var p: DenTint.Palette { tint.palette }
}

extension Color {
    // the room's colours follow the chosen tint (Settings › Colour); ink, coral and sage never change
    static var fgSurface: Color { Color(hex: Theme.p.surface) }
    static var fgRaised: Color { Color(hex: Theme.p.raised) }
    static var fgSunk: Color { Color(hex: Theme.p.sunk) }
    static let fgInk = Color(hex: 0xF4EDE2)
    static var fgMuted: Color { Color(hex: Theme.p.muted) }
    static var fgLine: Color { Color(hex: Theme.p.line) }
    static var fgLineStrong: Color { Color(hex: Theme.p.lineStrong) }
    static let fgCoral = Color(hex: 0xFF7657)
    static var fgOnCoral: Color { Color(hex: Theme.p.surface) }
    static let fgCoralText = Color(hex: 0xFF8A6E)
    static var fgCoralSoft: Color { Color(hex: Theme.p.coralSoft) }
    static let fgSage = Color(hex: 0x7FA391)
    static let fgSageText = Color(hex: 0xA7C9B6)
    static var fgSageSoft: Color { Color(hex: Theme.p.sageSoft) }

    // the names the rest of the app already used
    static let foxOrange = fgCoral
    static let cream = fgInk
    static var ink: Color { fgSurface }
    /// Habits and vitals all read as healthy progress, in sage. (Each vital is told apart by its thing in the den.)
    static func meter(_ m: Meter) -> Color { fgSage }

    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

extension Font {
    /// Manrope, scaling with the reader's text size. Weights: .medium, .semibold, .bold, .heavy (ExtraBold).
    static func fg(_ size: CGFloat, _ weight: Font.Weight = .medium, relativeTo style: Font.TextStyle = .body) -> Font {
        let name: String
        switch weight {
        case .heavy, .black: name = "Manrope-ExtraBold"
        case .bold: name = "Manrope-Bold"
        case .semibold: name = "Manrope-SemiBold"
        default: name = "Manrope-Medium"
        }
        return .custom(name, size: size, relativeTo: style)
    }
    static let fgAppTitle = fg(28, .heavy, relativeTo: .largeTitle)
    static let fgHeading2 = fg(20, .bold, relativeTo: .title3)
    static let fgHeading3 = fg(16, .bold, relativeTo: .headline)
    static let fgBody = fg(16, .medium)
    static let fgBodySmall = fg(14, .medium, relativeTo: .subheadline)
    static let fgCaption = fg(12, .semibold, relativeTo: .caption)
    static let fgStat = fg(22, .bold, relativeTo: .title2)
    /// Buttons, links and tabs: small, upper case, tracked wide.
    static let fgAction = fg(12, .heavy, relativeTo: .caption)
}

enum Foxglove {
    /// Navigation bars and lists in Manrope on Fox blue.
    static func applyAppearance() {
        let ink = UIColor(Color.fgInk)
        let bar = UINavigationBarAppearance()
        bar.configureWithTransparentBackground()
        bar.backgroundColor = UIColor(Color.fgSurface)
        if let f = UIFont(name: "Manrope-Bold", size: 17) { bar.titleTextAttributes = [.font: f, .foregroundColor: ink] }
        if let f = UIFont(name: "Manrope-ExtraBold", size: 30) { bar.largeTitleTextAttributes = [.font: f, .foregroundColor: ink, .kern: -0.9] }
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar
    }
}

/// A drafter's box: 1px edges with the top and left running a little past their corners.
struct DraftedEdges: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: r.minX - 5, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX + 3, y: r.minY))
            p.move(to: CGPoint(x: r.maxX, y: r.minY - 2)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY + 2))
            p.move(to: CGPoint(x: r.maxX + 2, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX - 2, y: r.maxY))
            p.move(to: CGPoint(x: r.minX, y: r.maxY + 2)); p.addLine(to: CGPoint(x: r.minX, y: r.minY - 4))
        }
    }
}

/// The editorial button: upper-case tracked label and a long arrow, in a drafted outline (or coral, once a view).
struct DraftedButtonStyle: ButtonStyle {
    enum Kind { case outline, primary, link }
    var kind: Kind = .outline
    func makeBody(configuration c: Configuration) -> some View {
        HStack(spacing: 12) {
            c.label.textCase(.uppercase).tracking(1.6)
            Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold))
                .offset(x: c.isPressed ? 4 : 0)
        }
        .font(.fgAction)
        .foregroundStyle(kind == .primary ? Color.fgOnCoral : Color.fgInk)
        .padding(.horizontal, kind == .link ? 0 : 18).padding(.vertical, kind == .link ? 6 : 15)
        .frame(maxWidth: kind == .link ? nil : .infinity)
        .background { if kind == .primary { RoundedRectangle(cornerRadius: 2).fill(Color.fgCoral) } }
        .overlay {
            switch kind {
            case .link: VStack { Spacer(); Rectangle().fill(Color.fgLineStrong).frame(height: 1).padding(.horizontal, -3) }
            default: DraftedEdges().stroke(kind == .primary ? Color.fgCoral : Color.fgLineStrong, lineWidth: 1)
            }
        }
        .opacity(c.isPressed ? 0.75 : 1)
        .animation(.easeOut(duration: 0.15), value: c.isPressed)
    }
}

/// A square, 44-point button with drafted edges (log a habit, open settings).
struct SquareButtonStyle: ButtonStyle {
    var filled = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(filled ? Color.fgSurface : Color.fgInk)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: 2).fill(filled ? Color.fgSage : Color.clear))
            .overlay { if !filled { DraftedEdges().stroke(Color.fgLineStrong, lineWidth: 1) } }
            .scaleEffect(c.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: c.isPressed)
            .contentShape(Rectangle())
    }
}

/// "Fig. 1" and a sentence, under a hairline: the caption below a drawing that explains something.
struct FigureCaption: View {
    var number = 1
    var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(Color.fgLine).frame(height: 1)
            (Text("Fig. \(number)   ").font(.fg(13, .heavy, relativeTo: .footnote)).foregroundColor(.fgInk)
             + Text(text).font(.fg(13, .semibold, relativeTo: .footnote)).foregroundColor(.fgMuted))
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.3), value: text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// A section's top: a 1.5-point ink rule, then the heading and a quiet note on the right.
struct RuledHeader: View {
    var title: String
    var note: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Rectangle().fill(Color.fgInk).frame(height: 1.5)
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.fgHeading2).tracking(-0.3).foregroundStyle(Color.fgInk)
                Spacer()
                if let note { Text(note).font(.fg(14, .semibold, relativeTo: .subheadline)).foregroundStyle(Color.fgMuted).contentTransition(.numericText()) }
            }
        }
    }
}

/// A small, square tag.
struct SquareTag: View {
    var text: String
    var tone: Tone = .plain
    enum Tone { case plain, coral, sage }
    var body: some View {
        Text(text).font(.fg(11, .heavy, relativeTo: .caption2)).textCase(.uppercase).tracking(1.2)
            .foregroundStyle(tone == .coral ? Color.fgCoralText : tone == .sage ? Color.fgSageText : Color.fgMuted)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 2).fill(tone == .coral ? Color.fgCoralSoft : tone == .sage ? Color.fgSageSoft : Color.fgSunk))
    }
}
