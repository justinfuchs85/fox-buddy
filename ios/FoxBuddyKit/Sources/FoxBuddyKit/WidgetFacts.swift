import Foundation

// What the Home Screen widget says about today, worked out once here so the widget, the Watch and the tests agree.
// No scores: how many habits are done, how many more make a good day, and which habit to offer next.

public extension Ledger {
    /// How many more whole habits would make today a good day (0 once it is one). Part-done habits count for
    /// their share, the same way a good day is worked out.
    func goodDayNeed(on day: Day) -> Int {
        let hs = activeHabits
        guard !hs.isEmpty, !isRestDay(day) else { return 0 }
        let have = hs.map { completion($0, on: day) }.reduce(0, +)
        return max(0, Int((Double(hs.count) * 0.5 - have - 1e-9).rounded(.up)))
    }

    /// Habits done today, of all of them (the widget's dots).
    func doneToday(_ day: Day) -> (done: Int, of: Int) {
        let hs = activeHabits
        return (hs.filter { completion($0, on: day) >= 1 }.count, hs.count)
    }

    /// The one habit the small "next up" widget offers: this week's ask if it's a tap habit not done today, then
    /// the tap habit done least over the last fortnight that isn't done today. nil when every tap habit is done.
    func nextUp(today: Day) -> Habit? {
        let taps = activeHabits.filter { $0.source == .tap && completion($0, on: today) < 1 }
        guard !taps.isEmpty else { return nil }
        if let a = asks[today.weekStart().key], let h = taps.first(where: { $0.id == a.habitID }) { return h }
        func rate(_ h: Habit) -> Int { (1...14).filter { completion(h, on: today.adding(-$0)) >= 1 }.count }
        return taps.min { (rate($0), $0.id) < (rate($1), $1.id) }
    }

    /// A day in the week strip, as a word: a good day, one habit short, a rest day, today still open, or neither.
    func weekMark(_ day: Day, today: Day) -> String {
        if isRestDay(day) { return "rest" }
        if goodDays.contains(day.key) || isGood(day) { return "good" }
        if day < today, oneAway(on: day) { return "almost" }
        return day == today ? "open" : "none"
    }
}
