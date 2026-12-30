import Foundation

// What he asks for. Each week (Monday to Sunday) he wants one thing for his room, and names one habit and
// how many days of it would get it: "He'd like a rug. Spend time with family on 2 days this week." Doing it
// draws the next piece of his room in straight away, ahead of the good days it would otherwise take.
// Missing it costs nothing: next week he asks again.

/// One week's ask.
public struct Ask: Codable, Equatable, Sendable {
    /// The week it's for: its Monday's day key.
    public var week: String
    public var habitID: String
    /// How many days of the habit (full days) it takes.
    public var times: Int
    /// What he wants. nil once every piece of his room is drawn (then he asks just because).
    public var piece: RoomPiece?
    /// Reached: kept for good once true, whatever happens to the habit's days afterwards.
    public var done: Bool

    public init(week: String, habitID: String, times: Int, piece: RoomPiece?, done: Bool = false) {
        self.week = week; self.habitID = habitID; self.times = times; self.piece = piece; self.done = done
    }
}

public extension Day {
    /// The Monday of this day's week.
    func weekStart(calendar: Calendar = .current) -> Day {
        var cal = calendar; cal.firstWeekday = 2
        let wd = cal.component(.weekday, from: date(calendar: cal))         // 1 = Sunday ... 7 = Saturday
        return adding(-((wd + 5) % 7), calendar: cal)
    }
    /// "Monday", "Tuesday"...
    func weekdayName(calendar: Calendar = .current) -> String {
        let f = DateFormatter(); f.calendar = calendar; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEEE"
        return f.string(from: date(calendar: calendar))
    }
}

public extension RoomPiece {
    /// How he asks for it.
    var wish: String {
        switch self {
        case .floorboards: return "He'd like a proper floor"
        case .frame: return "He'd like a frame for the wall"
        case .rug: return "He'd like a rug"
        case .curtains: return "He'd like some curtains"
        case .shelf: return "He'd like a shelf of books"
        case .lamp: return "He'd like a reading lamp"
        case .sillPlant: return "He'd like a plant for the sill"
        case .tree: return "He'd like a tree outside"
        case .picture: return "He'd like a picture for the frame"
        case .scarf: return "He'd like a hook for his scarf"
        case .titleBlock: return "He'd like to sign the drawing"
        }
    }
    /// The thing itself, for his letters ("my rug").
    var thing: String {
        switch self {
        case .floorboards: return "floorboards"
        case .frame: return "frame"
        case .rug: return "rug"
        case .curtains: return "curtains"
        case .shelf: return "bookshelf"
        case .lamp: return "reading lamp"
        case .sillPlant: return "plant for the sill"
        case .tree: return "tree"
        case .picture: return "picture"
        case .scarf: return "scarf hook"
        case .titleBlock: return "signature"
        }
    }
}

public extension Habit {
    /// What doing it once looks like, in a sentence with a count: "Read on 4 days", "Sleep 7 hours on 3 nights".
    func askLine(_ times: Int) -> String {
        let n = times, days = n == 1 ? "day" : "days", nights = n == 1 ? "night" : "nights"
        let t = target.formatted(.number.precision(.fractionLength(0...1)))
        switch source {
        case .steps: return "Walk \(Int(target).formatted()) steps on \(n) \(days)"
        case .exerciseMinutes: return "Exercise for \(t) minutes on \(n) \(days)"
        case .sleepHours: return "Sleep \(t) hours on \(n) \(nights)"
        case .tap:
            switch id {
            case "read": return "Read on \(n) \(days)"
            case "water": return "Drink \(t) glasses of water on \(n) \(days)"
            case "family": return "Spend time with family on \(n) \(days)"
            default: return target > 1 ? "\(name): \(t) \(unit.isEmpty ? "times" : unit) on \(n) \(days)" : "\(name) on \(n) \(days)"
            }
        }
    }
}

public extension Ledger {
    /// Asks reached, in all, before (and including) `day`'s week.
    func asksDone(through day: Day? = nil) -> Int {
        let limit = day?.weekStart().key
        return asks.values.filter { $0.done && (limit == nil || $0.week <= limit!) }.count
    }

    /// How many pieces of his room are drawn: those his good days have earned, plus one for each ask reached
    /// (always in order, so the room fills in the same way however it's earned).
    func builtCount(goodDays g: Int? = nil, through day: Day? = nil) -> Int {
        min(RoomPiece.allCases.count, RoomPiece.built(by: g ?? goodDays.count).count + asksDone(through: day))
    }
    var builtPieces: [RoomPiece] { Array(RoomPiece.allCases.prefix(builtCount())) }
    var nextPiece: RoomPiece? { let n = builtCount(); return n < RoomPiece.allCases.count ? RoomPiece.allCases[n] : nil }
    /// Good days until the next piece comes by good days alone (nil when the room is finished).
    var goodDaysToNextPiece: Int? {
        guard nextPiece != nil else { return nil }
        let byDays = RoomPiece.built(by: goodDays.count).count
        guard byDays < RoomPiece.allCases.count else { return nil }
        return RoomPiece.allCases[byDays].goodDays - goodDays.count
    }

    /// Full days of the ask's habit so far in its week (up to `today`).
    func progress(_ ask: Ask, today: Day = Day(Date())) -> Int {
        guard let h = habits.first(where: { $0.id == ask.habitID }), let start = Day(key: ask.week) else { return 0 }
        var n = 0, d = start
        for _ in 0..<7 { if d > today { break }; if completion(h, on: d) >= 1 { n += 1 }; d = d.adding(1) }
        return n
    }

    /// The ask for `today`'s week: made the first time it's needed, then kept as it is all week.
    @discardableResult
    mutating func ask(for today: Day = Day(Date())) -> Ask? {
        let week = today.weekStart()
        if let a = asks[week.key] { return a }
        guard let a = Self.choose(self, week: week) else { return nil }
        asks[week.key] = a
        return a
    }

    /// What he asks for in a week, from the two weeks before it: the habit you've done least often (but not
    /// never, which would be asking a lot), a little more often than you've been doing it. Same answer every
    /// time for the same den and week.
    static func choose(_ l: Ledger, week: Day) -> Ask? {
        let hs = l.activeHabits
        guard !hs.isEmpty else { return nil }
        func rate(_ h: Habit) -> Double {
            var n = 0, d = week.adding(-14)
            for _ in 0..<14 { if l.completion(h, on: d) >= 1 { n += 1 }; d = d.adding(1) }
            return Double(n) / 14
        }
        let rated = hs.map { ($0, rate($0)) }
        let seed = week.key.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) }
        func tie(_ h: Habit) -> UInt64 { h.id.unicodeScalars.reduce(seed) { ($0 &* 31) &+ UInt64($1.value) } }
        // the weakest habit that's had at least a couple of days lately; else (a new den) any, picked by the week
        let candidates = rated.filter { $0.1 >= 2.0 / 14 && $0.1 < 1 }
        let pool = candidates.isEmpty ? rated.filter { $0.1 < 1 } : candidates
        guard let pick = (pool.isEmpty ? rated : pool).min(by: { ($0.1, tie($0.0)) < ($1.1, tie($1.0)) }) else { return nil }
        let usual = pick.1 * 7
        let times = min(5, max(2, Int(usual.rounded()) + 1))
        let piece = l.builtCount(through: week.adding(-1)) < RoomPiece.allCases.count
            ? RoomPiece.allCases[min(RoomPiece.allCases.count - 1, l.builtCount(through: week.adding(-1)))] : nil
        return Ask(week: week.key, habitID: pick.0.id, times: times, piece: piece)
    }

    /// Marks this week's ask reached if it is. Returns true the moment it's reached.
    @discardableResult
    mutating func updateAsk(today: Day = Day(Date())) -> Bool {
        guard var a = ask(for: today), !a.done, progress(a, today: today) >= a.times else { return false }
        a.done = true
        asks[a.week] = a
        return true
    }
}
