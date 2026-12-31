import Foundation

/// What the Watch needs to show the den: today only, worked out on the phone (which has the whole ledger
/// and Apple Health). Small enough to send every time something changes.
public struct WatchDen: Codable, Equatable, Sendable {
    public var day: Day
    public var habits: [Habit]
    /// Today's amount per habit id.
    public var amounts: [String: Double]
    /// Each meter's value (Meter raw value -> 0...1), and their average.
    public var vitals: [String: Double]
    public var overall: Double
    public var mood: String
    public var line: String
    public var goodDayStreak: Int
    public var goodDaysKept: Int
    /// Each habit's current streak, in days.
    public var streaks: [String: Int]
    /// The last seven days, oldest first (good, almost, rest, open or none), and how many more habits make today
    /// a good day. Optional, so a den sent by an older iPhone app still opens.
    public var week: [String]?
    public var need: Int?
    /// The den's colour (a DenTint raw value). Optional for the same reason.
    public var tint: String?

    public init(day: Day, habits: [Habit], amounts: [String: Double], vitals: [String: Double], overall: Double,
                mood: String, line: String, goodDayStreak: Int, goodDaysKept: Int, streaks: [String: Int],
                week: [String]? = nil, need: Int? = nil, tint: String? = nil) {
        self.day = day; self.habits = habits; self.amounts = amounts; self.vitals = vitals; self.overall = overall
        self.mood = mood; self.line = line; self.goodDayStreak = goodDayStreak; self.goodDaysKept = goodDaysKept
        self.streaks = streaks; self.week = week; self.need = need; self.tint = tint
    }

    public static func from(_ l: Ledger, today: Day = Day(Date()), hour: Int = Calendar.current.component(.hour, from: Date())) -> WatchDen {
        let v = VitalsEngine.vitals(l, on: today)
        let look = FoxLook.from(v, hour: hour)
        let hs = l.activeHabits
        return WatchDen(day: today, habits: hs,
                        amounts: Dictionary(uniqueKeysWithValues: hs.map { ($0.id, l.amount($0.id, on: today)) }),
                        vitals: Dictionary(uniqueKeysWithValues: v.meters.map { ($0.rawValue, v[$0] ?? 0) }),
                        overall: v.overall, mood: look.mood, line: look.line,
                        goodDayStreak: l.goodDayStreak(today: today), goodDaysKept: l.goodDays.count,
                        streaks: Dictionary(uniqueKeysWithValues: hs.map { ($0.id, Streak.of($0, in: l, today: today).current) }),
                        week: (0..<7).map { l.weekMark(today.adding($0 - 6), today: today) }, need: l.goodDayNeed(on: today), tint: DenTint.current.rawValue)
    }

    /// Today's amount (0 if the den shown is from an earlier day: it's a new day and the phone hasn't said yet).
    public func amount(_ id: String, today: Day = Day(Date())) -> Double { day == today ? amounts[id] ?? 0 : 0 }
    public func completion(_ h: Habit, today: Day = Day(Date())) -> Double { min(1, amount(h.id, today: today) / h.target) }
    public func doneCount(today: Day = Day(Date())) -> Int { habits.filter { completion($0, today: today) >= 1 }.count }
    /// How many more make today a good day, as the Watch shows it now (worked out here after a tap on the Watch,
    /// before the phone answers; the same sum as the phone's).
    public func goodDayNeed(today: Day = Day(Date())) -> Int {
        guard !habits.isEmpty else { return 0 }
        let have = habits.map { completion($0, today: today) }.reduce(0, +)
        return max(0, Int((Double(habits.count) * 0.5 - have - 1e-9).rounded(.up)))
    }

    /// A tap on the Watch: shown straight away, and returned to send to the phone (which applies it to the
    /// real ledger and answers with a fresh den).
    public mutating func tap(_ h: Habit, today: Day = Day(Date())) -> WatchTap {
        if day != today { day = today; amounts = [:] }
        let t = WatchTap.tap(h, showing: amounts[h.id] ?? 0, day: today)
        amounts[h.id] = t.applied(to: amounts[h.id] ?? 0)
        return t
    }

    public func encoded() -> Data? { try? JSONEncoder().encode(self) }
    public static func decode(_ data: Data) -> WatchDen? { try? JSONDecoder().decode(WatchDen.self, from: data) }
}

/// A habit logged on the Watch, sent to the phone, which applies it to the real ledger. It says what the
/// tap meant ("done", "not done", "one more", "start again") rather than a running total, so a tap queued
/// while the phone was away can't undo something logged on the phone meanwhile.
public struct WatchTap: Codable, Equatable, Sendable {
    public enum Change: Codable, Equatable, Sendable { case set(Double), addOne }
    public var habit: String
    public var day: Day
    public var change: Change

    public init(habit: String, day: Day, change: Change) { self.habit = habit; self.day = day; self.change = change }

    /// What a tap on the Watch means, given what the Watch shows now (the same cycle as the app's tiles).
    public static func tap(_ h: Habit, showing now: Double, day: Day) -> WatchTap {
        if h.target <= 1 { return WatchTap(habit: h.id, day: day, change: .set(now >= 1 ? 0 : 1)) }
        if now >= h.target { return WatchTap(habit: h.id, day: day, change: .set(0)) }
        return WatchTap(habit: h.id, day: day, change: .addOne)
    }

    public var payload: [String: Any] {
        var p: [String: Any] = ["tap": habit, "day": day.key]
        switch change { case .set(let v): p["set"] = v; case .addOne: p["add"] = 1.0 }
        return p
    }
    public init?(_ p: [String: Any]) {
        guard let h = p["tap"] as? String, let k = p["day"] as? String, let d = Day(key: k) else { return nil }
        habit = h; day = d
        if let v = p["set"] as? Double { change = .set(v) } else if p["add"] != nil { change = .addOne } else { return nil }
    }

    /// What it does to an amount.
    public func applied(to now: Double) -> Double {
        switch change { case .set(let v): return max(0, v); case .addOne: return now + 1 }
    }

    /// What the phone does with it: only for a tap habit you still have, and only within the last week
    /// (the same days the app lets you fill in).
    @discardableResult
    public func apply(to l: inout Ledger, today: Day = Day(Date())) -> Bool {
        guard day <= today, day >= today.adding(-6),
              l.habits.contains(where: { $0.id == habit && $0.source == .tap }) else { return false }
        l.set(habit, on: day, to: applied(to: l.amount(habit, on: day)))
        return true
    }
}
