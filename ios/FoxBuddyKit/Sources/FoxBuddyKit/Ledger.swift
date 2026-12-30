import Foundation

/// A calendar day in your own time zone, as "2026-12-28". Days are the unit everything is counted in.
public struct Day: Hashable, Codable, Comparable, Sendable, CustomStringConvertible {
    public let key: String
    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        key = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    public init?(key: String) {
        guard key.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
        self.key = key
    }
    public func date(calendar: Calendar = .current) -> Date {
        let p = key.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) ?? Date()
    }
    public func adding(_ days: Int, calendar: Calendar = .current) -> Day {
        Day(calendar.date(byAdding: .day, value: days, to: date(calendar: calendar)) ?? Date(), calendar: calendar)
    }
    public static func < (a: Day, b: Day) -> Bool { a.key < b.key }
    public var description: String { key }
    public init(from decoder: Decoder) throws { key = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(key) }
}

/// Everything the den knows: your habits, what you did each day, and your rest days. Kept as one small
/// JSON file in the app group, so the app and the widget read the same thing.
public struct Ledger: Codable, Equatable, Sendable {
    public var habits: [Habit]
    /// day key -> habit id -> amount (steps, minutes, hours, taps)
    public var amounts: [String: [String: Double]]
    /// Days you said were rest days: they don't count against him.
    public var restDays: Set<String>
    /// The first day of the den: vitals are worked out from here.
    public var started: Day
    /// Every finished day that counted as a good one (half the habits or more), kept for good: this is what
    /// builds his room, and it only ever grows, whatever happens to the habits or the daily numbers later.
    public var goodDays: Set<String>
    /// The sketchbook's finished months ("2026-12" -> its page), written once a month is over.
    public var pages: [String: SketchPage]
    /// When the habit list was last changed (added, edited, deleted), so two copies of the den know whose
    /// list is newer when they're put back together. nil for a list nobody has touched yet.
    public var habitsChanged: Date?
    /// What he asked for each week (Monday's day key -> the ask), kept so a week's ask never changes once made.
    public var asks: [String: Ask]
    /// His Sunday letters (Monday's day key of the week they're about -> the letter), written once.
    public var letters: [String: Letter]

    public init(habits: [Habit] = Habit.starters, started: Day = Day(Date())) {
        self.habits = habits; self.amounts = [:]; self.restDays = []; self.started = started
        self.goodDays = []; self.pages = [:]; self.asks = [:]; self.letters = [:]
    }

    enum CodingKeys: String, CodingKey { case habits, amounts, restDays, started, goodDays, pages, habitsChanged, asks, letters }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        habits = try c.decode([Habit].self, forKey: .habits)
        amounts = try c.decode([String: [String: Double]].self, forKey: .amounts)
        restDays = try c.decode(Set<String>.self, forKey: .restDays)
        started = try c.decode(Day.self, forKey: .started)
        goodDays = try c.decodeIfPresent(Set<String>.self, forKey: .goodDays) ?? []      // added after 0.1
        pages = try c.decodeIfPresent([String: SketchPage].self, forKey: .pages) ?? [:]
        habitsChanged = try c.decodeIfPresent(Date.self, forKey: .habitsChanged)
        asks = try c.decodeIfPresent([String: Ask].self, forKey: .asks) ?? [:]
        letters = try c.decodeIfPresent([String: Letter].self, forKey: .letters) ?? [:]
    }

    public var activeHabits: [Habit] { habits.filter(\.active) }

    public func amount(_ habitID: String, on day: Day) -> Double { amounts[day.key]?[habitID] ?? 0 }

    /// Apple Health numbers replace what was there (Health is the source of truth for them).
    public mutating func set(_ habitID: String, on day: Day, to value: Double) {
        amounts[day.key, default: [:]][habitID] = max(0, value)
    }
    /// A tap adds one (or takes one away), never below zero.
    public mutating func tap(_ habitID: String, on day: Day, by delta: Double = 1) {
        let now = amount(habitID, on: day)
        set(habitID, on: day, to: now + delta)
    }
    /// Done-or-not habits toggle; counted ones add one, and start again after they're full.
    public mutating func tapCycle(_ habit: Habit, on day: Day) {
        let now = amount(habit.id, on: day)
        if habit.target <= 1 { set(habit.id, on: day, to: now >= 1 ? 0 : 1) }
        else { set(habit.id, on: day, to: now >= habit.target ? 0 : now + 1) }
    }

    public func isRestDay(_ day: Day) -> Bool { restDays.contains(day.key) }
    public mutating func setRestDay(_ day: Day, _ on: Bool) {
        if on { restDays.insert(day.key) } else { restDays.remove(day.key) }
    }

    /// Keeps the file small: drops days older than this many.
    public mutating func trim(keeping days: Int = 400, today: Day = Day(Date())) {
        let cutoff = today.adding(-days)
        amounts = amounts.filter { (Day(key: $0.key) ?? today) >= cutoff }
        restDays = restDays.filter { (Day(key: $0) ?? today) >= cutoff }
        if started < cutoff { started = cutoff }
    }

    /// 0 to 1: how much of a full day this habit got. Capped at 1, so doing more doesn't count extra.
    public func completion(_ habit: Habit, on day: Day) -> Double {
        min(1, amount(habit.id, on: day) / habit.target)
    }
}

/// Reads and writes the ledger in the app group's folder. Small enough to read whole every time.
public struct LedgerStore: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    /// The shared store, in the app group both the app and the widget belong to.
    public static func shared(appGroup: String = FoxBuddy.appGroup) -> LedgerStore {
        let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return LedgerStore(url: dir.appendingPathComponent("den.json"))
    }

    public func load() -> Ledger {
        guard let data = try? Data(contentsOf: url), let l = try? JSONDecoder().decode(Ledger.self, from: data) else { return Ledger() }
        return l
    }
    public func save(_ ledger: Ledger) {
        let enc = JSONEncoder(); enc.outputFormatting = [.sortedKeys]
        if let data = try? enc.encode(ledger) { try? data.write(to: url, options: [.atomic]) }
    }
    /// Read, change, write: what the app and the widget's buttons both do.
    @discardableResult
    public func update(_ change: (inout Ledger) -> Void) -> Ledger {
        var l = load(); change(&l); save(l); return l
    }
}

public enum FoxBuddy {
    public static let appGroup = "group.com.foxbuddy.den"
}
