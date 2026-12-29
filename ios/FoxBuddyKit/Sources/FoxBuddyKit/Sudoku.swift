import Foundation

/// Sudoku for the den's Take a minute: a puzzle a day at three levels, the same for everyone on that date,
/// each with exactly one solution. Cells are 0...80, row by row; 0 means empty.
public struct Sudoku: Codable, Equatable, Sendable {
    public var givens: [Int]
    public var solution: [Int]

    public enum Level: String, CaseIterable, Codable, Sendable {
        case gentle, steady, tricky
        /// How many numbers it starts with (it may keep a few more, when removing one would allow two answers).
        public var clues: Int { switch self { case .gentle: return 40; case .steady: return 33; case .tricky: return 27 } }
        public var title: String { switch self { case .gentle: return "Gentle"; case .steady: return "Steady"; case .tricky: return "Tricky" } }
    }

    public init(givens: [Int], solution: [Int]) { self.givens = givens; self.solution = solution }

    /// Today's puzzle at a level.
    public static func daily(_ day: Day, level: Level) -> Sudoku {
        let seed = (day.key + level.rawValue).unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        return make(seed: seed, clues: level.clues)
    }

    public static func make(seed: UInt64, clues: Int) -> Sudoku {
        var rng = SplitMix(seed)
        var full = Array(repeating: 0, count: 81)
        _ = fill(&full, &rng)
        var puzzle = full
        var order = Array(0..<81); order.shuffle(using: &rng)
        var left = 81
        for i in order where left > clues {
            let keep = puzzle[i]
            puzzle[i] = 0
            if solutions(puzzle, limit: 2) == 1 { left -= 1 } else { puzzle[i] = keep }
        }
        return Sudoku(givens: puzzle, solution: full)
    }

    // MARK: the solver (bit masks, fewest-candidates-first)

    static func candidates(_ g: [Int], _ i: Int) -> Int {
        let r = i / 9, c = i % 9, br = r / 3 * 3, bc = c / 3 * 3
        var used = 0
        for k in 0..<9 {
            used |= 1 << g[r * 9 + k]; used |= 1 << g[k * 9 + c]
            used |= 1 << g[(br + k / 3) * 9 + bc + k % 3]
        }
        return ~used & 0b11_1111_1110
    }

    /// How many solutions there are, counting no further than `limit`.
    public static func solutions(_ g: [Int], limit: Int = 2) -> Int {
        var g = g, count = 0
        func go() {
            if count >= limit { return }
            var best = -1, bestMask = 0, bestN = 10
            for i in 0..<81 where g[i] == 0 {
                let m = candidates(g, i), n = m.nonzeroBitCount
                if n == 0 { return }
                if n < bestN { best = i; bestMask = m; bestN = n; if n == 1 { break } }
            }
            if best < 0 { count += 1; return }
            for d in 1...9 where bestMask & (1 << d) != 0 {
                g[best] = d; go(); g[best] = 0
                if count >= limit { return }
            }
        }
        go()
        return count
    }

    private static func fill(_ g: inout [Int], _ rng: inout SplitMix) -> Bool {
        guard let i = g.firstIndex(of: 0) else { return true }
        var ds = Array(1...9); ds.shuffle(using: &rng)
        let m = candidates(g, i)
        for d in ds where m & (1 << d) != 0 {
            g[i] = d
            if fill(&g, &rng) { return true }
        }
        g[i] = 0
        return false
    }

    // MARK: checking a grid in progress

    /// Cells whose number clashes with another in the same row, column or box.
    public static func conflicts(_ g: [Int]) -> Set<Int> {
        var out = Set<Int>()
        for i in 0..<81 where g[i] != 0 {
            let r = i / 9, c = i % 9, br = r / 3 * 3, bc = c / 3 * 3
            for k in 0..<9 {
                for j in [r * 9 + k, k * 9 + c, (br + k / 3) * 9 + bc + k % 3] where j != i && g[j] == g[i] { out.insert(i) }
            }
        }
        return out
    }

    public func solved(_ g: [Int]) -> Bool { g == solution }
}

/// A small, fast, seedable random number generator, so a date always makes the same puzzle.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
