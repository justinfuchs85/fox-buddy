import Foundation

// The long clock. His vitals go up and down day to day; this only ever goes up. Good days (half the
// habits or more) are kept for good, each one inks in a little more of his room, and each month becomes
// a page in the sketchbook.

/// The parts of his room, in the order they get drawn in, and how many good days (in all, not in a row)
/// each one takes. 180 good days finishes the drawing; each weekly ask reached draws the next piece early
/// (Asks.swift), so it usually comes sooner.
public enum RoomPiece: String, CaseIterable, Codable, Sendable {
    case floorboards, frame, rug, curtains, shelf, lamp, sillPlant, tree, picture, scarf, titleBlock

    public var goodDays: Int {
        switch self {
        case .floorboards: return 3
        case .frame: return 7
        case .rug: return 14
        case .curtains: return 21
        case .shelf: return 30
        case .lamp: return 45
        case .sillPlant: return 60
        case .tree: return 90
        case .picture: return 120
        case .scarf: return 150
        case .titleBlock: return 180
        }
    }

    /// What it's called on its own ("a rug").
    public var name: String {
        switch self {
        case .floorboards: return "Floorboards"
        case .frame: return "A frame on the wall"
        case .rug: return "A rug"
        case .curtains: return "Curtains"
        case .shelf: return "A shelf of books"
        case .lamp: return "A lamp"
        case .sillPlant: return "A plant on the sill"
        case .tree: return "A tree outside"
        case .picture: return "A picture for the frame"
        case .scarf: return "A hook and a scarf"
        case .titleBlock: return "His signature"
        }
    }

    /// One dry line for when it appears.
    public var line: String {
        switch self {
        case .floorboards: return "The floor is an actual floor now."
        case .frame: return "Empty for now. He has plans."
        case .rug: return "Somewhere softer to sit."
        case .curtains: return "The place is starting to look lived in."
        case .shelf: return "He says he's read all of them."
        case .lamp: return "For the evenings."
        case .sillPlant: return "The other plant is jealous."
        case .tree: return "The view got better."
        case .picture: return "The frame finally has something in it."
        case .scarf: return "He's planning to stay."
        case .titleBlock: return "The drawing is finished, and it's signed."
        }
    }

    /// The pieces built by a number of good days.
    public static func built(by goodDays: Int) -> [RoomPiece] { allCases.filter { goodDays >= $0.goodDays } }
    public static func next(after goodDays: Int) -> RoomPiece? { allCases.first { goodDays < $0.goodDays } }
}

/// One month of the sketchbook: how the den looked at the end of it and what went into it.
public struct SketchPage: Codable, Equatable, Sendable, Identifiable {
    /// "2026-12"
    public var month: String
    public var id: String { month }
    /// Good days that month.
    public var goodDays: Int
    /// Good days in all by the end of the month (so the page can draw the room as it was then).
    public var goodDaysSoFar: Int
    /// His vitals on the month's last day.
    public var vitals: [Meter: Double]
    /// Per habit: what it added up to that month, and on how many days it was full.
    public var totals: [Total]
    /// Rest days that month.
    public var restDays: Int
    /// Weekly asks reached in all by the end of the month (each drew a piece early). nil on older pages.
    public var asksSoFar: Int?

    public struct Total: Codable, Equatable, Sendable {
        public var habitID: String
        public var name: String
        public var source: HabitSource
        public var unit: String
        public var amount: Double
        public var fullDays: Int
    }

    public init(month: String, goodDays: Int, goodDaysSoFar: Int, vitals: [Meter: Double], totals: [Total], restDays: Int) {
        self.month = month; self.goodDays = goodDays; self.goodDaysSoFar = goodDaysSoFar
        self.vitals = vitals; self.totals = totals; self.restDays = restDays
    }

    public var built: [RoomPiece] {
        Array(RoomPiece.allCases.prefix(min(RoomPiece.allCases.count, RoomPiece.built(by: goodDaysSoFar).count + (asksSoFar ?? 0))))
    }
}

extension Day {
    /// "2026-12"
    public var monthKey: String { String(key.prefix(7)) }
}

public extension Ledger {
    /// Good days in all, counting today once it's good.
    func goodDayCount(today: Day = Day(Date())) -> Int {
        goodDays.count + (!goodDays.contains(today.key) && (dayCompletion(on: today) ?? 0) >= 0.5 ? 1 : 0)
    }

    /// Writes down every finished day (before today) that was good and isn't written down yet, and the page
    /// for every finished month that hasn't one. Returns the room pieces this added, for the "new in his den"
    /// note. Days already written down are never taken away.
    @discardableResult
    mutating func recordProgress(today: Day = Day(Date()), calendar: Calendar = .current) -> [RoomPiece] {
        let before = builtCount()
        var d = started
        while d < today {
            if !goodDays.contains(d.key), !isRestDay(d), (dayCompletion(on: d) ?? 0) >= 0.5 { goodDays.insert(d.key) }
            d = d.adding(1, calendar: calendar)
        }
        // pages for finished months, from the first month to last month
        var month = started.monthKey
        while month < today.monthKey {
            if pages[month] == nil { pages[month] = page(for: month, today: today, calendar: calendar) }
            month = Self.month(after: month)
        }
        updateAsk(today: today)                    // this week's ask, reached today: the next piece now
        let after = builtCount()
        return Array(RoomPiece.allCases[before..<max(before, after)])
    }

    /// A month's page. For this month it's "so far" (and not saved).
    func page(for month: String, today: Day = Day(Date()), calendar: Calendar = .current) -> SketchPage {
        var days: [Day] = []
        var d = Day(key: month + "-01") ?? today
        while d.monthKey == month, d <= today { days.append(d); d = d.adding(1, calendar: calendar) }
        let good = days.filter { goodDays.contains($0.key) || ($0 == today && (dayCompletion(on: $0) ?? 0) >= 0.5) }.count
        let soFar = goodDays.filter { $0 <= (days.last?.key ?? month) }.count + (days.last == today && !goodDays.contains(today.key) && (dayCompletion(on: today) ?? 0) >= 0.5 ? 1 : 0)
        let last = days.last ?? today
        let v = VitalsEngine.vitals(self, on: last).values
        let totals = habits.compactMap { h -> SketchPage.Total? in
            let amount = days.reduce(0) { $0 + self.amount(h.id, on: $1) }
            let full = days.filter { completion(h, on: $0) >= 1 }.count
            guard amount > 0 || h.active else { return nil }
            return .init(habitID: h.id, name: h.name, source: h.source, unit: h.unit, amount: amount, fullDays: full)
        }
        var p = SketchPage(month: month, goodDays: good, goodDaysSoFar: soFar, vitals: v, totals: totals,
                           restDays: days.filter { isRestDay($0) }.count)
        p.asksSoFar = asksDone(through: last)
        return p
    }

    /// Every page, newest first: the finished months as saved, then this month so far.
    func sketchbook(today: Day = Day(Date()), calendar: Calendar = .current) -> [SketchPage] {
        var all = Array(pages.values)
        if !all.contains(where: { $0.month == today.monthKey }) { all.append(page(for: today.monthKey, today: today, calendar: calendar)) }
        return all.sorted { $0.month > $1.month }
    }

    static func month(after m: String) -> String {
        let p = m.split(separator: "-").compactMap { Int($0) }
        guard p.count == 2 else { return m }
        return p[1] == 12 ? String(format: "%04d-01", p[0] + 1) : String(format: "%04d-%02d", p[0], p[1] + 1)
    }
}
