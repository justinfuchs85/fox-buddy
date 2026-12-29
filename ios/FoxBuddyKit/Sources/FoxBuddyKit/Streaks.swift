import Foundation

/// A habit's streak, worked out from its whole history so it's always the same answer:
/// - A day counts when the habit was met in full.
/// - A rest day neither counts nor breaks it.
/// - Every 7 days in a row earns a freeze (you can hold 2). A missed day uses one up instead of ending the
///   streak; with none left, the streak starts again.
/// - Today doesn't break anything until it's over.
public struct Streak: Equatable, Sendable {
    public var current = 0
    public var best = 0
    public var freezes = 0
    /// Days a freeze covered (shown with a snowflake on the calendar).
    public var frozen: Set<Day> = []
    /// Milestones reached (7, 30, 100, 365) in this habit's best run, lowest first.
    public var milestones: [Int] = []

    public static let freezeEvery = 7
    public static let maxFreezes = 2
    public static let milestoneDays = [7, 30, 100, 365]

    public static func of(_ habit: Habit, in ledger: Ledger, today: Day = Day(Date())) -> Streak {
        var s = Streak()
        var day = ledger.started
        var guardDays = 0
        while day <= today && guardDays < 1000 {
            defer { day = day.adding(1); guardDays += 1 }
            if ledger.completion(habit, on: day) >= 1 {
                s.current += 1
                if s.current % freezeEvery == 0 { s.freezes = min(maxFreezes, s.freezes + 1) }
                s.best = max(s.best, s.current)
            } else if ledger.isRestDay(day) || day == today {
                continue
            } else if s.freezes > 0, s.current > 0 {
                s.freezes -= 1; s.frozen.insert(day)
            } else {
                s.current = 0; s.freezes = 0
            }
        }
        s.milestones = milestoneDays.filter { s.best >= $0 }
        return s
    }

    /// The milestone that a change just reached, if any: compare the streak before and after.
    public static func newMilestone(before: Streak, after: Streak) -> Int? {
        milestoneDays.last { after.current >= $0 && before.current < $0 }
    }
}

/// One square on a habit's calendar.
public struct CalendarDay: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable { case before, missed, partial, done, frozen, rest, today }
    public var day: Day
    public var kind: Kind
    public var completion: Double
    public var id: String { day.key }
}

public extension Ledger {
    /// The last `weeks` weeks of a habit, Sunday to Saturday, oldest first, ending with this week.
    func calendar(_ habit: Habit, weeks: Int = 16, today: Day = Day(Date()), calendar cal: Calendar = .current) -> [CalendarDay] {
        let streak = Streak.of(habit, in: self, today: today)
        let weekday = cal.component(.weekday, from: today.date(calendar: cal))      // 1 = Sunday
        let first = today.adding(-(weeks - 1) * 7 - (weekday - 1), calendar: cal)
        var out: [CalendarDay] = []
        var d = first
        while d <= today.adding(7 - weekday, calendar: cal) {
            let c = completion(habit, on: d)
            let kind: CalendarDay.Kind
            if d > today { kind = .before }
            else if d < started { kind = .before }
            else if c >= 1 { kind = .done }
            else if streak.frozen.contains(d) { kind = .frozen }
            else if isRestDay(d) { kind = .rest }
            else if d == today { kind = c > 0 ? .partial : .today }
            else { kind = c > 0 ? .partial : .missed }
            out.append(CalendarDay(day: d, kind: kind, completion: c))
            d = d.adding(1, calendar: cal)
        }
        return out
    }

    /// Kept for the habit rows: the current streak.
    func streak(_ habit: Habit, today: Day = Day(Date())) -> Int { Streak.of(habit, in: self, today: today).current }
}

/// How full a vital looks in the den: 0 (empty, wilting, a mess) to 3 (heaped, blooming, tidy).
public enum DenLevel {
    public static func of(_ value: Double) -> Int {
        switch value {
        case ..<0.35: return 0
        case ..<0.6: return 1
        case ..<0.85: return 2
        default: return 3
        }
    }
}

// MARK: whole days

extension Ledger {
    /// How much of a day's habits got done, 0...1 (each habit counts the same, capped at full). Nil with no habits.
    public func dayCompletion(on day: Day) -> Double? {
        let hs = activeHabits
        guard !hs.isEmpty else { return nil }
        return hs.map { completion($0, on: day) }.reduce(0, +) / Double(hs.count)
    }

    /// Good days in a row: days where at least half his habits got done. Rest days are skipped, and today only
    /// counts once it's good (an unfinished today doesn't break the run).
    public func goodDayStreak(today: Day = Day(Date()), calendar: Calendar = .current) -> Int {
        var run = 0, d = today
        if (dayCompletion(on: d) ?? 0) >= 0.5 { run = 1 }
        d = d.adding(-1, calendar: calendar)
        while d >= started {
            if isRestDay(d) { d = d.adding(-1, calendar: calendar); continue }
            guard (dayCompletion(on: d) ?? 0) >= 0.5 else { break }
            run += 1; d = d.adding(-1, calendar: calendar)
        }
        return run
    }
}
