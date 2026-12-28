import Foundation

/// His vitals on a day: each meter from 0 to 1. A meter with no habits feeding it is left out.
public struct Vitals: Equatable, Sendable {
    public var values: [Meter: Double]
    public init(_ values: [Meter: Double] = [:]) { self.values = values }
    public subscript(_ m: Meter) -> Double? { values[m] }
    public var meters: [Meter] { Meter.allCases.filter { values[$0] != nil } }
    /// The average of the meters he has.
    public var overall: Double {
        let v = values.values
        return v.isEmpty ? 0.5 : v.reduce(0, +) / Double(v.count)
    }
    /// The lowest meter, and its value.
    public var lowest: (Meter, Double)? {
        meters.compactMap { m in values[m].map { (m, $0) } }.min { $0.1 < $1.1 }
    }
}

/// How his vitals move, day by day. The rules, on purpose:
/// - Each meter fades a little each day (to 82%) and rises with what you did that day, so a missed day is a
///   small dip, never a cliff, and he never gets to zero (the floor is 12%).
/// - What you did is capped per habit: a full day counts once, and 25,000 steps count the same as 8,000.
/// - One full day brings him from the floor to about 82%. A steady run of full days holds him near 96%.
/// - A rest day holds him where he was.
/// - Today counts as you go, and never drops him below where the fade alone would leave him.
public enum VitalsEngine {
    public static let fade = 0.82
    public static let gain = 0.8
    public static let floor = 0.12
    public static let start = 0.6

    /// How full a meter's day was: the average of its habits' completion (0 to 1), or nil with no habits.
    public static func dayScore(_ ledger: Ledger, meter: Meter, on day: Day) -> Double? {
        let hs = ledger.activeHabits.filter { $0.meter == meter }
        guard !hs.isEmpty else { return nil }
        return hs.map { ledger.completion($0, on: day) }.reduce(0, +) / Double(hs.count)
    }

    public static func step(_ previous: Double, score: Double) -> Double {
        let kept = previous * fade
        return min(1, max(floor, kept + gain * score * (1 - kept)))
    }

    /// His vitals on `day`, worked out from the den's first day.
    public static func vitals(_ ledger: Ledger, on day: Day) -> Vitals {
        var v: [Meter: Double] = [:]
        for meter in Meter.allCases where ledger.activeHabits.contains(where: { $0.meter == meter }) { v[meter] = start }
        guard !v.isEmpty, day >= ledger.started else { return Vitals(v) }
        var d = ledger.started
        var guardDays = 0
        while d <= day && guardDays < 800 {
            for meter in v.keys {
                guard let prev = v[meter] else { continue }
                if ledger.isRestDay(d) { continue }
                v[meter] = step(prev, score: dayScore(ledger, meter: meter, on: d) ?? 0)
            }
            d = d.adding(1); guardDays += 1
        }
        return Vitals(v)
    }
}

/// How he looks in the den, from his vitals and the time of day: a mood his drawings have, and a line.
public struct FoxLook: Equatable, Sendable {
    public var mood: String          // one of the character's loops: awake, idle, night, longhaul, waiting
    public var line: String
    public var low: Meter?

    public init(mood: String, line: String, low: Meter?) { self.mood = mood; self.line = line; self.low = low }

    public static func from(_ vitals: Vitals, hour: Int) -> FoxLook {
        if hour >= 22 || hour < 6 { return FoxLook(mood: "night", line: "Asleep. Back in the morning.", low: nil) }
        if let (m, value) = vitals.lowest, value < 0.35 {
            switch m {
            case .energy: return FoxLook(mood: "idle", line: "Flat out. A walk would perk him up.", low: m)
            case .rest: return FoxLook(mood: "longhaul", line: "Running on fumes. An early night would help.", low: m)
            case .focus: return FoxLook(mood: "waiting", line: "His desk's a mess. Start the day with your launch sequence?", low: m)
            case .spirit: return FoxLook(mood: "idle", line: "Tail's down. Read a bit, or call someone?", low: m)
            }
        }
        if vitals.overall >= 0.75 { return FoxLook(mood: "awake", line: "Full of beans.", low: nil) }
        if vitals.overall >= 0.5 { return FoxLook(mood: "awake", line: "Doing fine.", low: nil) }
        return FoxLook(mood: "idle", line: "A bit sleepy. Nothing one good day won't fix.", low: nil)
    }
}
