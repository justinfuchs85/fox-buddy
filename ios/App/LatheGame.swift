import SwiftUI
import FoxBuddyKit

/// Turning a piece of wood: it spins, a dashed line shows the shape, and you drag along it to carve.
/// No timer; tap Done when it looks right.
struct LatheGame: View {
    var end: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lathe = Lathe()
    @State private var shape: Lathe.Shape = LatheGame.nextShape()
    @State private var touch: CGPoint?
    @State private var last: CGPoint?
    @State private var chips: [Chip] = []
    @State private var cutTicks = 0
    @State private var removedSinceTick = 0.0

    struct Chip { var p: CGPoint; var v: CGVector; var born: Date; var spin: Double }

    // Wood, lit from above: the lathe's only warm colour besides him.
    static let wood = Color(red: 0.79, green: 0.64, blue: 0.48)
    static let woodLight = Color(red: 0.91, green: 0.79, blue: 0.64)
    static let woodDark = Color(red: 0.55, green: 0.40, blue: 0.27)

    private var target: [Double] { shape.profile }

    var body: some View {
        VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Turn \(shape.name)").font(.fgHeading3).foregroundStyle(Color.fgInk)
                    Spacer()
                    Text("\(lathe.match(target))%").font(.fg(15, .bold)).monospacedDigit().foregroundStyle(Color.fgMuted)
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 20).padding(.top, 14)

                // Lying down, like a real lathe, so there's room above and below it for the chisel and your hand.
                GeometryReader { cg in
                    TimelineView(.animation(paused: reduceMotion)) { tl in
                        Canvas { ctx, size in
                            draw(ctx, Geo(size: size), t: tl.date.timeIntervalSinceReferenceDate)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in cut(to: v.location, geo: Geo(size: cg.size)) }
                        .onEnded { _ in touch = nil; last = nil })
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("The lathe. Drag the chisel along the wood to carve it down to the dashed shape. \(lathe.match(target)) percent match.")
                .accessibilityAddTraits(.allowsDirectInteraction)

                HStack(spacing: 24) {
                    Text("Drag the chisel along the wood").font(.fgCaption).foregroundStyle(Color.fgMuted)
                    Spacer()
                    Button("Done") { end(Lathe.verdict(lathe.match(target), shape: shape)) }
                        .buttonStyle(DraftedButtonStyle(kind: .primary)).fixedSize()
                }
                .padding(.horizontal, 20).padding(.bottom, 24).frame(height: 76)
        }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: cutTicks)
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-demoLathe") {     // half turned, for screenshots
                shape = .vase
                let t = shape.profile
                for i in 0..<Int(Double(Lathe.columns) * 0.62) { lathe.carve(at: (Double(i) + 0.5) / Double(Lathe.columns), depth: t[i] + 0.03, width: 0.6) }
            }
            #endif
        }
    }

    // MARK: layout

    /// Where the blank sits in the canvas.
    struct Geo {
        let size: CGSize
        var left: Double { 34 }
        var right: Double { Double(size.width) - 34 }
        var cy: Double { Double(size.height) * 0.4 }                 // a little high: the chisel and your hand mostly work below it
        var maxR: Double { min(Double(size.height) * 0.22, (right - left) * 0.27) }
        func x(_ i: Int) -> Double { left + (Double(i) + 0.5) / Double(Lathe.columns) * (right - left) }
    }

    // MARK: carving

    /// How far the chisel's tip reaches past your finger, so the finger holds the handle, clear of the line.
    static let reach = 92.0

    /// Where the chisel's tip is for a finger at `p`: straight in towards the middle of the wood.
    static func tip(_ p: CGPoint, _ geo: Geo) -> CGPoint {
        let off = Double(p.y) - geo.cy, side: Double = off < 0 ? -1 : 1
        return CGPoint(x: p.x, y: geo.cy + side * max(0, abs(off) - reach))
    }

    private func cut(to finger: CGPoint, geo: Geo) {
        touch = finger
        let p = Self.tip(finger, geo)
        let from = last.map { Self.tip($0, geo) } ?? p
        last = finger
        // carve along the whole stroke, so a fast drag doesn't skip
        let steps = max(1, Int(hypot(p.x - from.x, p.y - from.y) / 3))
        var removed = 0.0
        for s in 1...steps {
            let f = Double(s) / Double(steps)
            let x = Double(from.x) + (Double(p.x) - Double(from.x)) * f
            let y = Double(from.y) + (Double(p.y) - Double(from.y)) * f
            let along = (x - geo.left) / (geo.right - geo.left)
            guard along > -0.02, along < 1.02 else { continue }
            removed += lathe.carve(at: along, depth: abs(y - geo.cy) / geo.maxR)
        }
        guard removed > 0 else { return }
        removedSinceTick += removed
        if removedSinceTick > 0.25 { removedSinceTick = 0; cutTicks += 1 }
        // shavings curl off the top, away from the chisel (not with Reduce Motion)
        guard !reduceMotion else { return }
        let now = Date()
        let n = min(4, Int(removed * 6) + 1)
        for _ in 0..<n {
            // thrown off the side being cut, away from the middle
            let side: Double = Double(p.y) < geo.cy ? -1 : 1
            chips.append(Chip(p: p, v: CGVector(dx: .random(in: -90...90), dy: side * .random(in: 120...260)), born: now, spin: .random(in: 0...6)))
        }
        if chips.count > 80 { chips.removeFirst(chips.count - 80) }
    }

    // MARK: drawing

    private func draw(_ ctx: GraphicsContext, _ g: Geo, t: Double) {
        let ink = Color.fgInk
        // the lathe: headstock, tailstock and the bed under them, in pencil
        var bed = Path(); bed.move(to: CGPoint(x: 10, y: g.cy + g.maxR + 26)); bed.addLine(to: CGPoint(x: g.size.width - 10, y: g.cy + g.maxR + 26))
        ctx.stroke(bed, with: .color(ink.opacity(0.35)), lineWidth: 1.2)
        let head = CGRect(x: 8, y: g.cy - g.maxR * 0.7, width: g.left - 14, height: g.maxR * 1.4 + 26 + g.maxR * 0.3)
        ctx.stroke(Path(roundedRect: head, cornerRadius: 3), with: .color(ink.opacity(0.45)), lineWidth: 1.2)
        var tail = Path()
        tail.move(to: CGPoint(x: g.right + 2, y: g.cy))
        tail.addLine(to: CGPoint(x: g.right + 22, y: g.cy - 10)); tail.addLine(to: CGPoint(x: g.size.width - 8, y: g.cy - 10))
        tail.addLine(to: CGPoint(x: g.size.width - 8, y: g.cy + g.maxR + 26)); tail.addLine(to: CGPoint(x: g.right + 22, y: g.cy + g.maxR + 26))
        tail.addLine(to: CGPoint(x: g.right + 22, y: g.cy + 10)); tail.closeSubpath()
        ctx.stroke(tail, with: .color(ink.opacity(0.45)), lineWidth: 1.2)

        // the wood
        let r = lathe.radii
        var body = Path()
        body.move(to: CGPoint(x: g.left, y: g.cy - r[0] * g.maxR))
        for i in r.indices { body.addLine(to: CGPoint(x: g.x(i), y: g.cy - r[i] * g.maxR)) }
        body.addLine(to: CGPoint(x: g.right, y: g.cy - r[r.count - 1] * g.maxR))
        body.addLine(to: CGPoint(x: g.right, y: g.cy + r[r.count - 1] * g.maxR))
        for i in r.indices.reversed() { body.addLine(to: CGPoint(x: g.x(i), y: g.cy + r[i] * g.maxR)) }
        body.addLine(to: CGPoint(x: g.left, y: g.cy + r[0] * g.maxR))
        body.closeSubpath()
        ctx.fill(body, with: .linearGradient(Gradient(stops: [
            .init(color: Self.woodDark, location: 0), .init(color: Self.woodLight, location: 0.32),
            .init(color: Self.wood, location: 0.62), .init(color: Self.woodDark, location: 1)]),
            startPoint: CGPoint(x: 0, y: g.cy - g.maxR), endPoint: CGPoint(x: 0, y: g.cy + g.maxR)))

        // grain going round: lines on the front of the turning wood, which follow whatever shape it is now
        var grain = ctx
        grain.clip(to: body)
        let turn = reduceMotion ? 0.3 : (t * 0.7).truncatingRemainder(dividingBy: 1)
        for k in 0..<9 {
            let a = (Double(k) / 9 + turn) * 2 * .pi
            let front = cos(a)
            guard front > 0.05 else { continue }
            var line = Path()
            for i in r.indices {
                let y = g.cy + sin(a) * r[i] * g.maxR
                i == 0 ? line.move(to: CGPoint(x: g.x(i), y: y)) : line.addLine(to: CGPoint(x: g.x(i), y: y))
            }
            grain.stroke(line, with: .color(Self.woodDark.opacity(0.35 * front)), lineWidth: 1)
        }

        // the shape to turn, dashed, both edges
        for side in [-1.0, 1.0] {
            var line = Path()
            for i in target.indices {
                let p = CGPoint(x: g.x(i), y: g.cy + side * target[i] * g.maxR)
                i == 0 ? line.move(to: p) : line.addLine(to: p)
            }
            ctx.stroke(line, with: .color(ink.opacity(0.75)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [5, 4]))
        }
        // the centre line, faint, like a drawing's axis
        var axis = Path(); axis.move(to: CGPoint(x: g.left - 8, y: g.cy)); axis.addLine(to: CGPoint(x: g.right + 8, y: g.cy))
        ctx.stroke(axis, with: .color(ink.opacity(0.18)), style: StrokeStyle(lineWidth: 0.8, dash: [10, 3, 2, 3]))

        // the chisel: steel blade to the tip, handle under your finger; resting beside the wood when you let go
        let finger = touch ?? CGPoint(x: g.left + (g.right - g.left) * 0.78, y: g.cy + g.maxR + Self.reach + 24)
        let tipP = Self.tip(finger, g)
        let side: Double = Double(finger.y) < g.cy ? -1 : 1
        let fy = Double(finger.y), ty = Double(tipP.y), fx = Double(finger.x)
        let held = touch != nil
        let bladeEnd = fy - side * 14                                   // the blade meets the handle just past the finger
        var blade = Path()
        blade.addRoundedRect(in: CGRect(x: fx - 4.5, y: min(ty, bladeEnd), width: 9, height: abs(bladeEnd - ty)), cornerSize: CGSize(width: 2, height: 2))
        ctx.fill(blade, with: .linearGradient(Gradient(colors: [Color(white: 0.62), Color(white: 0.92), Color(white: 0.7)]),
                                               startPoint: CGPoint(x: fx - 4.5, y: 0), endPoint: CGPoint(x: fx + 4.5, y: 0)))
        ctx.stroke(blade, with: .color(ink.opacity(0.5)), lineWidth: 0.8)
        var ferrule = Path(); ferrule.addRect(CGRect(x: fx - 7, y: bladeEnd - (side < 0 ? 6 : 0), width: 14, height: 6))
        ctx.fill(ferrule, with: .color(Color(white: 0.75)))
        let hStart = bladeEnd + side * 6, hEnd = fy + side * 62
        var handle = Path()
        handle.addRoundedRect(in: CGRect(x: fx - 9, y: min(hStart, hEnd), width: 18, height: abs(hEnd - hStart)), cornerSize: CGSize(width: 9, height: 9))
        ctx.fill(handle, with: .linearGradient(Gradient(colors: [Color.fgSage.opacity(0.75), Color.fgSage, Color.fgSage.opacity(0.65)]),
                                                startPoint: CGPoint(x: fx - 9, y: 0), endPoint: CGPoint(x: fx + 9, y: 0)))
        ctx.stroke(handle, with: .color(ink.opacity(0.45)), lineWidth: 0.8)
        if held {
            // where it's cutting: a small mark at the tip, on the line you're following
            ctx.fill(Path(ellipseIn: CGRect(x: tipP.x - 2.5, y: tipP.y - 2.5, width: 5, height: 5)), with: .color(Color.fgCoral))
        }

        // shavings
        let now = Date()
        for c in chips {
            let age = now.timeIntervalSince(c.born)
            guard age < 0.9 else { continue }
            let x = Double(c.p.x) + c.v.dx * age
            let y = Double(c.p.y) + c.v.dy * age + 420 * age * age
            var curl = Path()
            curl.addArc(center: CGPoint(x: x, y: y), radius: 3.5, startAngle: .radians(c.spin + age * 9), endAngle: .radians(c.spin + age * 9 + 4.2), clockwise: false)
            ctx.stroke(curl, with: .color(Self.woodLight.opacity(1 - age / 0.9)), lineWidth: 1.6)
        }
    }

    /// A different shape from last time.
    static func nextShape() -> Lathe.Shape {
        let d = UserDefaults.standard
        let last = d.string(forKey: "lathe.last")
        let s = Lathe.Shape.allCases.filter { $0.rawValue != last }.randomElement() ?? .vase
        d.set(s.rawValue, forKey: "lathe.last")
        return s
    }
}
