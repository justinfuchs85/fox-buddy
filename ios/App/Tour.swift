import SwiftUI
import FoxBuddyKit

/// The tour of the den: after the welcome pages (and again from settings), it dims the screen, cuts a
/// window around one part at a time, and says what that part does. Six stops, top to bottom and back up.
enum TourStop: Int, CaseIterable, Hashable {
    case den, vitals, habits, week, rest, menu

    var title: String {
        switch self {
        case .den: return "This is his den"
        case .vitals: return "His journal"
        case .habits: return "Your habits"
        case .week: return "The week"
        case .rest: return "Days off"
        case .menu: return "Make it yours"
        }
    }

    var body: String {
        switch self {
        case .den:
            return "His bowl, bed, plant and desk fill up, plump up, bloom or tidy up as you keep your habits. Tap one to see the weeks behind it. The room itself gets drawn in, piece by piece, as good days add up. Tap him and he'll do something."
        case .vitals:
            return "He writes a line or two every day about what you did. Once a week he asks for something for his room, and doing it draws it in early. On Sundays he writes you a letter."
        case .habits:
            return "Tap the square to log one, and watch him: he reacts to each one. Steps, exercise and sleep come from Apple Health by themselves. Tap a row for its streak and calendar, or hold it to take one back."
        case .week:
            return "A dot for each of the last seven days: filled for a good day, a ring with a dot for one habit short. Tap a past day to fill in something you forgot."
        case .rest:
            return "Sick, travelling, or just not today: a rest day doesn't count against him or any streak."
        case .menu:
            return "Change a goal, turn habits off or add your own. The tour is in here too, if you want it again."
        }
    }

    /// Where the den screen scrolls to show this stop.
    var scrollID: String {
        switch self {
        case .menu, .den: return "tour-top"
        case .week: return "tour-week"
        case .vitals: return "tour-vitals"
        case .habits: return "tour-habits"
        case .rest: return "tour-rest"
        }
    }
}

struct TourAnchors: PreferenceKey {
    static var defaultValue: [TourStop: Anchor<CGRect>] = [:]
    static func reduce(value: inout [TourStop: Anchor<CGRect>], nextValue: () -> [TourStop: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

extension View {
    /// Marks this view as a stop on the tour (nil marks nothing).
    func tourStop(_ stop: TourStop?) -> some View {
        anchorPreference(key: TourAnchors.self, value: .bounds) { a in stop.map { [$0: a] } ?? [:] }
    }
}

/// The dimmed screen with a window around the current stop, drafted edges round the window, and a card
/// with the step boxes, what it is, and Next.
struct TourOverlay: View {
    let anchors: [TourStop: Anchor<CGRect>]
    let proxy: GeometryProxy
    let stop: TourStop
    var next: () -> Void
    var skip: () -> Void
    @State private var cardHeight: CGFloat = 220

    var body: some View {
        let size = proxy.size
        let hole = anchors[stop].map { proxy[$0].insetBy(dx: -10, dy: -8) } ?? .zero
        let below = hole.maxY + 16 + cardHeight < size.height - proxy.safeAreaInsets.bottom
        ZStack(alignment: .topLeading) {
            Cutout(hole: hole).fill(Color.fgSunk.opacity(0.84), style: FillStyle(eoFill: true))
                .contentShape(Rectangle()).onTapGesture { next() }
                .accessibilityHidden(true)
            DraftedEdges().stroke(Color.fgInk.opacity(0.85), lineWidth: 1)
                .frame(width: hole.width, height: hole.height)
                .offset(x: hole.minX, y: hole.minY)
                .accessibilityHidden(true)
            card
                .background(GeometryReader { g in Color.clear.onAppear { cardHeight = g.size.height }
                    .onChange(of: g.size.height) { _, h in cardHeight = h } })
                .padding(.horizontal, 16)
                .offset(y: below ? hole.maxY + 16 : max(proxy.safeAreaInsets.top + 8, hole.minY - 16 - cardHeight))
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: stop)
        .animation(.spring(response: 0.45, dampingFraction: 0.86), value: hole)
        .ignoresSafeArea()
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                ForEach(TourStop.allCases, id: \.self) { s in
                    Text("\(s.rawValue + 1)")
                        .font(.fg(11, .heavy, relativeTo: .caption2)).monospacedDigit()
                        .frame(width: 22, height: 22)
                        .foregroundStyle(s == stop ? Color.fgOnCoral : s.rawValue < stop.rawValue ? Color.fgInk : Color.fgMuted)
                        .background(RoundedRectangle(cornerRadius: 2).fill(s == stop ? Color.fgCoral : Color.clear))
                        .overlay { if s != stop { RoundedRectangle(cornerRadius: 2).stroke(Color.fgLine, lineWidth: 1) } }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(stop.rawValue + 1) of \(TourStop.allCases.count)")
            Text(stop.title).font(.fgHeading2).tracking(-0.3).foregroundStyle(Color.fgInk)
                .accessibilityAddTraits(.isHeader)
            Text(stop.body).font(.fgBodySmall).lineSpacing(3).foregroundStyle(Color.fgMuted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if stop != TourStop.allCases.last {
                    Button("Skip the tour", action: skip).buttonStyle(DraftedButtonStyle(kind: .link))
                }
                Spacer()
                Button(stop == TourStop.allCases.last ? "Start" : "Next", action: next)
                    .buttonStyle(DraftedButtonStyle(kind: stop == TourStop.allCases.last ? .primary : .outline))
                    .fixedSize()
            }
            .padding(.top, 4)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.fgRaised))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.fgLine, lineWidth: 1))
        .id(stop)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}

/// The whole screen with a rounded window cut out of it.
struct Cutout: Shape {
    var hole: CGRect
    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(hole.minX, hole.minY), .init(hole.width, hole.height)) }
        set { hole = CGRect(x: newValue.first.first, y: newValue.first.second, width: newValue.second.first, height: newValue.second.second) }
    }
    func path(in r: CGRect) -> Path {
        var p = Path(r.insetBy(dx: -50, dy: -50))
        if hole.width > 0 { p.addRoundedRect(in: hole, cornerSize: CGSize(width: 6, height: 6)) }
        return p
    }
}
