import Foundation

/// The lathe in Take a Minute: a spinning blank of wood, a shape to turn it to, and a chisel that only
/// ever takes wood away. The blank is a row of radii (1 = untouched, the stock's full width), one per
/// sliver along its length.
public struct Lathe: Equatable, Sendable {
    public static let columns = 96
    /// The thinnest it can be cut (so it never parts in two).
    public static let minRadius = 0.12

    public enum Shape: String, CaseIterable, Sendable {
        case vase, candlestick, beads, spindle, egg, goblet
        public var name: String {
            switch self {
            case .vase: return "a vase"
            case .candlestick: return "a candlestick"
            case .beads: return "a string of beads"
            case .spindle: return "a spindle"
            case .egg: return "an egg"
            case .goblet: return "a goblet"
            }
        }
        /// The shape's radius at t (0 = the headstock end, 1 = the tailstock end).
        func radius(_ t: Double) -> Double {
            func bump(_ c: Double, _ w: Double) -> Double { exp(-pow((t - c) / w, 2)) }
            func step(_ a: Double, _ b: Double) -> Double { let x = min(1, max(0, (t - a) / (b - a))); return x * x * (3 - 2 * x) }
            switch self {
            case .vase:        return 0.4 + 0.48 * bump(0.62, 0.22) - 0.16 * bump(0.2, 0.07) + 0.14 * bump(0.05, 0.04)
            case .candlestick: return 0.24 + 0.6 * step(0.8, 0.92) + 0.26 * bump(0.3, 0.035) + 0.2 * bump(0.5, 0.03) + 0.22 * bump(0.08, 0.05)
            case .beads:       return 0.3 + 0.55 * pow(abs(sin(4 * .pi * t)), 0.7)
            case .spindle:     return 0.26 + 0.6 * pow(sin(.pi * t), 1.4)
            case .egg:         return 0.86 * pow(max(0, 1 - pow((t - 0.52) / 0.42, 2)), 0.5) * (1 - 0.12 * t)
            case .goblet:      return 0.2 + 0.68 * step(0.5, 0.62) * (1 - 0.25 * step(0.85, 1)) + 0.55 * (1 - step(0.06, 0.16)) + 0.12 * bump(0.33, 0.03)
            }
        }
        /// The shape across the blank, kept inside what the wood allows.
        public var profile: [Double] {
            (0..<Lathe.columns).map { i in
                let t = (Double(i) + 0.5) / Double(Lathe.columns)
                return min(0.94, max(Lathe.minRadius + 0.04, radius(t)))
            }
        }
    }

    public var radii: [Double]
    public init() { radii = Array(repeating: 1, count: Self.columns) }

    /// Cuts down to `depth` (0...1, as a radius) at `x` (0...1 along the blank), with a round-nosed chisel
    /// `width` columns either side. Returns how much wood came off.
    @discardableResult
    public mutating func carve(at x: Double, depth: Double, width: Double = 3) -> Double {
        let c = x * Double(Self.columns) - 0.5
        let lo = max(0, Int((c - width).rounded(.down))), hi = min(Self.columns - 1, Int((c + width).rounded(.up)))
        guard lo <= hi else { return 0 }
        var removed = 0.0
        for j in lo...hi {
            let d = abs(Double(j) - c) / max(width, 0.5)
            guard d <= 1 else { continue }
            let cutTo = max(Self.minRadius, depth + d * d * 0.3)       // the round nose: shallower towards its edges
            if radii[j] > cutTo { removed += radii[j] - cutTo; radii[j] = cutTo }
        }
        return removed
    }

    /// How close the wood is to the shape, 0...100. Cutting past the line counts as much as leaving too much.
    public func match(_ target: [Double]) -> Int {
        guard target.count == radii.count else { return 0 }
        let err = zip(radii, target).map { abs($0 - $1) }.reduce(0, +) / Double(radii.count)
        return Int((max(0, 1 - err / 0.22) * 100).rounded())
    }

    /// A word from him about the result.
    public static func verdict(_ match: Int, shape: Shape) -> String {
        switch match {
        case 95...: return "\(match)% match. That's \(shape.name) you could sell."
        case 85..<95: return "\(match)% match. Clearly \(shape.name)."
        case 70..<85: return "\(match)% match. Craft-fair quality, which is a compliment."
        case 40..<70: return "\(match)% match. It's abstract. He likes it anyway."
        default: return "\(match)% match. Still mostly a log. Restful, though."
        }
    }
}
