import Foundation

/// His four vitals. Each is fed by a group of your habits.
public enum Meter: String, Codable, CaseIterable, Sendable {
    case energy, rest, focus, spirit

    public var title: String {
        switch self {
        case .energy: return "Energy"
        case .rest: return "Rest"
        case .focus: return "Focus"
        case .spirit: return "Spirit"
        }
    }
    public var symbol: String {
        switch self {
        case .energy: return "bolt.fill"
        case .rest: return "moon.fill"
        case .focus: return "scope"
        case .spirit: return "sparkles"
        }
    }
}

/// Where a habit's numbers come from.
public enum HabitSource: String, Codable, Sendable {
    case steps             // Apple Health: steps that day
    case exerciseMinutes   // Apple Health: exercise minutes that day (the green ring)
    case sleepHours        // Apple Health: hours asleep the night before
    case tap               // you, in the app or from the widget: one tap is one (a glass, a chapter, done)
}

public struct Habit: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var meter: Meter
    public var source: HabitSource
    /// What counts as a full day: 8,000 steps, 30 minutes, 7 hours, 6 glasses, 1 for done.
    public var target: Double
    /// The unit as it reads after a number ("steps", "min", "h", "glasses"); empty for done-or-not habits.
    public var unit: String
    /// An SF Symbol.
    public var symbol: String
    public var active: Bool

    public init(id: String, name: String, meter: Meter, source: HabitSource, target: Double,
                unit: String = "", symbol: String, active: Bool = true) {
        self.id = id; self.name = name; self.meter = meter; self.source = source
        self.target = max(target, 0.0001); self.unit = unit; self.symbol = symbol; self.active = active
    }

    public var fromHealth: Bool { source != .tap }

    /// The habits a new den starts with.
    public static let starters: [Habit] = [
        Habit(id: "steps", name: "Walk", meter: .energy, source: .steps, target: 8000, unit: "steps", symbol: "figure.walk"),
        Habit(id: "exercise", name: "Exercise", meter: .energy, source: .exerciseMinutes, target: 30, unit: "min", symbol: "figure.run"),
        Habit(id: "sleep", name: "Sleep", meter: .rest, source: .sleepHours, target: 7, unit: "h", symbol: "bed.double.fill"),
        Habit(id: "read", name: "Read", meter: .spirit, source: .tap, target: 1, symbol: "book.fill"),
        Habit(id: "water", name: "Water", meter: .spirit, source: .tap, target: 6, unit: "glasses", symbol: "drop.fill"),
        Habit(id: "family", name: "Family time", meter: .spirit, source: .tap, target: 1, symbol: "heart.fill"),
    ]
}
