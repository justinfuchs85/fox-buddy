import SwiftUI
import Combine
import FoxBuddyKit

// Take a minute: three very small games in Narmeset's den, for a breather instead of a scroll. Offline, no
// ads, no levels, nothing to unlock, a minute or so each. Drawn the den's way: chalk lines on Fox blue.

enum MinuteGame: String, CaseIterable, Identifiable {
    case breathe, leaves, stack, lathe, sudoku
    var id: String { rawValue }
    var title: String {
        switch self { case .breathe: return "Breathe with him"; case .leaves: return "Catch the leaves"; case .stack: return "Stack the books"; case .lathe: return "The lathe"; case .sudoku: return "Sudoku" }
    }
    var line: String {
        switch self { case .breathe: return "One minute, in and out"; case .leaves: return "Sixty seconds, no rush"; case .stack: return "Until it falls"; case .lathe: return "Shape spinning wood, no timer"; case .sudoku: return "Today's puzzle, no timer" }
    }
    var symbol: String {
        switch self { case .breathe: return "wind"; case .leaves: return "leaf"; case .stack: return "books.vertical"; case .lathe: return "hammer"; case .sudoku: return "square.grid.3x3" }
    }
}

/// The list in the den.
struct TakeAMinute: View {
    var play: (MinuteGame) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RuledHeader(title: "Take a minute", note: "Instead of scrolling").padding(.bottom, 4)
            ForEach(MinuteGame.allCases) { g in
                Button { play(g) } label: {
                    HStack(spacing: 14) {
                        Image(systemName: g.symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.fgMuted).frame(width: 26)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(g.title).font(.fgHeading3).foregroundStyle(Color.fgInk)
                            Text(g.line).font(.fg(13, .semibold, relativeTo: .footnote)).foregroundStyle(Color.fgMuted)
                        }
                        Spacer()
                        Image(systemName: "play.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.fgInk)
                            .frame(width: 44, height: 44).overlay(DraftedEdges().stroke(Color.fgLineStrong, lineWidth: 1))
                    }
                    .padding(.vertical, 14).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(g.title). \(g.line)")
                Rectangle().fill(Color.fgLine).frame(height: 1)
            }
        }
    }
}

/// Full screen: the game, a way out, and a line from him at the end.
struct GameScreen: View {
    let game: MinuteGame
    var done: () -> Void
    @State private var result: String?
    @State private var round = 0
    @State private var started = Date()

    var body: some View {
        ZStack {
            Color.fgSurface.ignoresSafeArea()
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    FoxView(mood: result == nil ? (game == .breathe ? "idle" : "awake") : "awake", clip: result == nil ? nil : "tap_disco_idle")
                        .frame(width: 64, height: 64).accessibilityHidden(true)
                    Text(game.title).font(.fgHeading2).tracking(-0.3).foregroundStyle(Color.fgInk)
                    Spacer()
                    Button { finish(nil) } label: { Image(systemName: "xmark") }
                        .buttonStyle(SquareButtonStyle()).accessibilityLabel("Close")
                }
                .padding(.horizontal, 20).padding(.top, 8)
                Group {
                    switch game {
                    case .breathe: BreatheGame { result = $0 }
                    case .leaves: LeavesGame { result = $0 }
                    case .stack: StackGame { result = $0 }
                    case .lathe: LatheGame { result = $0 }
                    case .sudoku: SudokuGame { result = $0 }
                    }
                }
                .id(round)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let r = result {
                VStack(alignment: .leading, spacing: 14) {
                    Text(r).font(.fgHeading2).tracking(-0.3).foregroundStyle(Color.fgInk).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 24) {
                        Button("Again") { result = nil; round += 1; started = Date() }.buttonStyle(DraftedButtonStyle(kind: .outline)).fixedSize()
                        Button("Back to the den") { finish(r) }.buttonStyle(DraftedButtonStyle(kind: .link))
                    }
                }
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.fgRaised))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.fgLine, lineWidth: 1))
                .padding(20)
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: result)
        .sensoryFeedback(.success, trigger: result != nil)
        .statusBarHidden()
    }

    private func finish(_ r: String?) {
        let secs = Date().timeIntervalSince(started)
        UsageStore.shared().record(.init(at: Date(), kind: .game, detail: game.rawValue, seconds: secs))
        Analytics.shared.log("game_played", ["game": game.rawValue, "seconds": String(Int(min(secs, 3600))), "finished": result == nil ? "no" : "yes"])
        done()
    }
}

// MARK: breathe

/// A ring that grows for four seconds (in), holds for two, and shrinks for six (out), five times: a minute.
struct BreatheGame: View {
    var end: (String) -> Void
    @State private var t: Double = 0
    private let clock = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private static let cycle = 12.0, rounds = 5.0

    private var c: Double { t.truncatingRemainder(dividingBy: Self.cycle) }
    private var word: String { c < 4 ? "In" : c < 6 ? "Hold" : "Out" }
    private var k: Double {
        if c < 4 { return ease(c / 4) }
        if c < 6 { return 1 }
        return 1 - ease((c - 6) / 6)
    }
    private var phase: Int {
        let step: Int = c < 4 ? 0 : (c < 6 ? 1 : 2)
        return Int(t / Self.cycle) * 3 + step
    }
    private var secondsLeft: Int { max(0, Int(Self.cycle * Self.rounds - t + 0.99)) }

    var body: some View {
        GeometryReader { g in
            let side: CGFloat = min(g.size.width, g.size.height) * 0.8
            let grow = CGFloat(0.42 + 0.58 * k)
            ZStack {
                ForEach(0..<2, id: \.self) { i in
                    Circle().stroke(Color.fgInk.opacity(i == 0 ? 0.75 : 0.35), lineWidth: 1.2)
                        .frame(width: side * grow + CGFloat(i) * 3)
                        .offset(x: CGFloat(i) * 1.5, y: CGFloat(i) * -1)
                }
                Circle().stroke(Color.fgInk.opacity(0.1), lineWidth: 0.8).frame(width: side)
                VStack(spacing: 6) {
                    Text(word).font(.fg(34, .heavy, relativeTo: .largeTitle)).foregroundStyle(Color.fgInk)
                        .contentTransition(.opacity).animation(.easeInOut(duration: 0.4), value: word)
                    Text("\(secondsLeft)s").font(.fgCaption).monospacedDigit().foregroundStyle(Color.fgMuted)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: phase)
        .onReceive(clock) { _ in
            guard t < Self.cycle * Self.rounds else { return }
            t += 1.0 / 30
            if t >= Self.cycle * Self.rounds { end(["That's a minute. He looks calmer too.", "A minute of breathing. Better than a minute of scrolling.", "Done. He's thinking about a nap now."].randomElement()!) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Breathe \(word.lowercased())")
    }
    private func ease(_ x: Double) -> Double { x * x * (3 - 2 * x) }
}

// MARK: catch the leaves

/// Leaves drift down past the window for a minute; tap one to catch it. Nothing is lost by missing one.
struct LeavesGame: View {
    var end: (String) -> Void
    struct Leaf: Identifiable { let id = UUID(); var x: Double; var y: Double; let speed: Double; let sway: Double; let spin: Double; let born: Double }
    @State private var leaves: [Leaf] = []
    @State private var caught = 0
    @State private var t: Double = 0
    @State private var nextLeaf: Double = 0.3
    @State private var size: CGSize = .zero
    private let clock = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private static let length = 60.0

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Canvas { ctx, s in
                    for l in leaves {
                        let x = CGFloat(l.x + sin(l.sway + (t - l.born) * 1.3) * 22)
                        var c = ctx
                        c.translateBy(x: x, y: CGFloat(l.y))
                        c.rotate(by: .radians(sin((t - l.born) * l.spin) * 0.8))
                        c.stroke(Self.leafPath, with: .color(Color.fgInk.opacity(0.85)), lineWidth: 1.3)
                    }
                    // the pile at the bottom, growing with what you've caught
                    let pile = CGFloat(min(caught, 40))
                    var p = Path()
                    p.move(to: CGPoint(x: s.width * 0.2, y: s.height - 20))
                    p.addQuadCurve(to: CGPoint(x: s.width * 0.8, y: s.height - 20), control: CGPoint(x: s.width * 0.5, y: s.height - 20 - pile * 2.2))
                    ctx.stroke(p, with: .color(Color.fgInk.opacity(0.5)), lineWidth: 1.2)
                    var floor = Path(); floor.move(to: CGPoint(x: 12, y: s.height - 20)); floor.addLine(to: CGPoint(x: s.width - 12, y: s.height - 20))
                    ctx.stroke(floor, with: .color(Color.fgInk.opacity(0.25)), lineWidth: 0.8)
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap($0.location) })
                HStack {
                    Text("\(caught)").font(.fgStat).monospacedDigit().foregroundStyle(Color.fgInk).contentTransition(.numericText())
                    Text(caught == 1 ? "leaf" : "leaves").font(.fgCaption).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Text("\(max(0, Int(Self.length - t + 0.99)))s").font(.fgCaption).monospacedDigit().foregroundStyle(Color.fgMuted)
                }
                .padding(.horizontal, 20).padding(.top, 12)
                .allowsHitTesting(false)
            }
            .onAppear { size = g.size }
            .onChange(of: g.size) { _, s in size = s }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: caught)
        .onReceive(clock) { _ in step(1.0 / 30) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Catch the leaves. \(caught) caught.")
        .accessibilityAction(named: "Catch a leaf") { if let l = leaves.first { leaves.removeAll { $0.id == l.id }; caught += 1 } }
    }

    private func step(_ dt: Double) {
        guard t < Self.length, size.width > 0 else { return }
        t += dt
        nextLeaf -= dt
        if nextLeaf <= 0 {
            nextLeaf = Double.random(in: 0.9...1.6)
            let w = Double(size.width)
            leaves.append(Leaf(x: Double.random(in: 40...max(41, w - 40)), y: -20, speed: Double.random(in: 55...85),
                               sway: Double.random(in: 0...6), spin: Double.random(in: 0.8...1.6), born: t))
        }
        for i in leaves.indices { leaves[i].y += leaves[i].speed * dt }
        let bottom = Double(size.height) + 20
        leaves.removeAll { $0.y > bottom }
        if t >= Self.length {
            let best = UserDefaults.standard.integer(forKey: "best.leaves")
            if caught > best { UserDefaults.standard.set(caught, forKey: "best.leaves") }
            end(caught == 0 ? "None caught. He enjoyed watching them anyway."
                : "\(caught) \(caught == 1 ? "leaf" : "leaves"). He's going to jump in that pile.\(caught > best && best > 0 ? " Your best yet." : "")")
        }
    }

    private func tap(_ p: CGPoint) {
        guard t < Self.length else { return }
        if let l = leaves.min(by: { dist($0, p) < dist($1, p) }), dist(l, p) < 44 {
            leaves.removeAll { $0.id == l.id }; caught += 1
        }
    }
    private func dist(_ l: Leaf, _ p: CGPoint) -> Double {
        let x: Double = l.x + sin(l.sway + (t - l.born) * 1.3) * 22
        return hypot(x - Double(p.x), l.y - Double(p.y))
    }

    static let leafPath: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: -12))
        p.addQuadCurve(to: CGPoint(x: 0, y: 12), control: CGPoint(x: 12, y: 0))
        p.addQuadCurve(to: CGPoint(x: 0, y: -12), control: CGPoint(x: -12, y: 0))
        p.move(to: CGPoint(x: 0, y: -10)); p.addLine(to: CGPoint(x: 0, y: 16))
        return p
    }()
}

// MARK: stack the books

/// A book slides back and forth over the stack; tap to drop it. Whatever hangs over the edge falls off, so the
/// stack narrows. It ends when a book misses entirely.
struct StackGame: View {
    var end: (String) -> Void
    struct Book { var x: Double; var w: Double }
    @State private var stack: [Book] = []
    @State private var moving = Book(x: 0, w: 0)
    @State private var dir = 1.0
    @State private var over = false
    @State private var size: CGSize = .zero
    private let clock = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private static let h = 22.0
    private var W: Double { Double(size.width) }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                Canvas { ctx, s in
                    let base = Double(s.height) - 40, shift = max(0, Double(stack.count) - 10) * Self.h
                    let right = Double(s.width) - 12
                    var desk = Path(); desk.move(to: CGPoint(x: 12, y: base + shift)); desk.addLine(to: CGPoint(x: right, y: base + shift))
                    ctx.stroke(desk, with: .color(Color.fgInk.opacity(0.4)), lineWidth: 1.2)
                    for (i, b) in stack.enumerated() { book(ctx, b, y: base + shift - Double(i + 1) * Self.h, top: false) }
                    if !over { book(ctx, moving, y: base + shift - Double(stack.count + 1) * Self.h - 18, top: true) }
                }
                .contentShape(Rectangle())
                .onTapGesture { drop() }
                HStack {
                    Text("\(max(0, stack.count - 1))").font(.fgStat).monospacedDigit().foregroundStyle(Color.fgInk).contentTransition(.numericText())
                    Text(stack.count - 1 == 1 ? "book" : "books").font(.fgCaption).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Text("Tap to drop").font(.fgCaption).foregroundStyle(Color.fgMuted)
                }
                .padding(.horizontal, 20).padding(.top, 12)
                .allowsHitTesting(false)
            }
            .onAppear { size = g.size; reset() }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: stack.count)
        .onReceive(clock) { _ in slide(1.0 / 30) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stack the books. \(max(0, stack.count - 1)) stacked.")
        .accessibilityAddTraits(.allowsDirectInteraction)
    }

    private func reset() {
        let w = W * 0.5
        stack = [Book(x: (W - w) / 2, w: w)]        // the first one sits on the desk already
        moving = Book(x: 12, w: w); dir = 1; over = false
    }

    private func slide(_ dt: Double) {
        guard !over, size.width > 0 else { return }
        let speed = 120 + Double(stack.count) * 9
        moving.x += dir * speed * dt
        if moving.x + moving.w > W - 12 { moving.x = W - 12 - moving.w; dir = -1 }
        if moving.x < 12 { moving.x = 12; dir = 1 }
    }

    private func drop() {
        guard !over, let top = stack.last else { return }
        let lo = max(top.x, moving.x), hi = min(top.x + top.w, moving.x + moving.w)
        guard hi - lo > 4 else {
            over = true
            let n = stack.count - 1, best = UserDefaults.standard.integer(forKey: "best.stack")
            if n > best { UserDefaults.standard.set(n, forKey: "best.stack") }
            end(n == 0 ? "It slid right off. He says the shelf is crooked." : "\(n) \(n == 1 ? "book" : "books") high. He's read at least two of them.\(n > best && best > 0 ? " Your best yet." : "")")
            return
        }
        // a near-perfect drop snaps square, so a steady hand is rewarded
        let snapped = abs(moving.x - top.x) < 4
        stack.append(snapped ? top : Book(x: lo, w: hi - lo))
        let nw = snapped ? top.w : hi - lo
        moving = Book(x: dir > 0 ? 12 : W - 12 - nw, w: nw)
    }

    private func book(_ ctx: GraphicsContext, _ b: Book, y: Double, top: Bool) {
        let r = CGRect(x: b.x, y: y, width: b.w, height: Self.h - 3)
        ctx.stroke(Path(roundedRect: r, cornerRadius: 2), with: .color(Color.fgInk.opacity(top ? 0.95 : 0.75)), lineWidth: 1.2)
        var spine = Path(); spine.move(to: CGPoint(x: r.minX + 8, y: r.minY + 4)); spine.addLine(to: CGPoint(x: r.minX + 8, y: r.maxY - 4))
        ctx.stroke(spine, with: .color(Color.fgInk.opacity(0.4)), lineWidth: 0.8)
    }
}
