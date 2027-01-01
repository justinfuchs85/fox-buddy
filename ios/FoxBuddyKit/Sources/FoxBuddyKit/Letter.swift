import Foundation

// His Sunday letter: a few short paragraphs about the week, in his voice, written once (from Sunday at 5pm,
// or the first open after) and kept in the sketchbook. It says what went well, how the ask went, the weak
// spot, how the good days compare with last week, and what he'd like next week (which becomes next week's
// ask, so the letter and the ask always agree).

public struct Letter: Codable, Equatable, Sendable, Identifiable {
    /// The week it's about: its Monday's day key.
    public var week: String
    public var id: String { week }
    public var paragraphs: [String]
    /// The piece the week's ask drew in, if it did (the letter's picture).
    public var piece: RoomPiece?
    /// Which paragraphs speak of Apple Health habits (left out of the iCloud backup). nil on none.
    public var health: [Int]?
}

public extension Habit {
    /// What doing it is, in the past tense: "walked", "read", "saw the family".
    var didIt: String {
        switch source {
        case .steps: return "walked"
        case .exerciseMinutes: return "exercised"
        case .sleepHours: return "slept properly"
        case .tap:
            switch id {
            case "read": return "read"
            case "water": return "drank your water"
            case "family": return "saw the family"
            default: return "did \(name.lowercased())"
            }
        }
    }
}

public extension Ledger {
    /// The week a letter is due for now: this week from Sunday at 5pm, otherwise last week. nil before the
    /// den has a whole week behind it.
    func letterWeek(today: Day = Day(Date()), hour: Int) -> Day? {
        let thisWeek = today.weekStart()
        let sunday = today == thisWeek.adding(6)
        let week = sunday && hour >= 17 ? thisWeek : thisWeek.adding(-7)
        return started <= week.adding(2) ? week : nil          // it needs most of the week to say anything
    }

    /// The letter due now, written (and next week's ask made) the first time it's asked for.
    @discardableResult
    mutating func letter(today: Day = Day(Date()), hour: Int) -> Letter? {
        guard let week = letterWeek(today: today, hour: hour) else { return nil }
        if let l = letters[week.key] { return l }
        let l = Letters.write(&self, week: week, today: today)
        letters[week.key] = l
        return l
    }
}

public enum Letters {
    static func write(_ l: inout Ledger, week: Day, today: Day) -> Letter {
        let days = (0..<7).map { week.adding($0) }.filter { $0 <= today && $0 >= l.started }
        let hs = l.activeHabits
        func full(_ h: Habit) -> [Day] { days.filter { l.completion(h, on: $0) >= 1 } }
        var ps: [String] = [], health: [Int] = []
        func add(_ p: String, from h: Habit?) { if h?.fromHealth == true { health.append(ps.count) }; ps.append(p) }

        // 1. what went well
        if let best = hs.max(by: { (full($0).count, Journal.dice(week, $0.id, 97)) < (full($1).count, Journal.dice(week, $1.id, 97)) }),
           full(best).count >= 3 {
            let n = full(best).count
            if n == days.count && n == 7 {
                add("You \(best.didIt) every day this week. I've got nothing smart to say about it. Well done.", from: best)
            } else if n == days.count - 1, let missed = days.first(where: { l.completion(best, on: $0) < 1 }) {
                let wd = missed.weekdayName()
                add("You \(best.didIt) every day but \(wd), which I respect. \(Journal.pick(["\(wd)s are hard.", "\(wd) was probably busy.", "\(wd) gets a pass."], week, "excuse"))", from: best)
            } else {
                add("You \(best.didIt) on \(n) days. Not bad. Not bad at all.", from: best)
            }
        } else {
            ps.append("Quiet week. That's allowed. I spent most of it on the rug, thinking.")
        }

        // 2. the ask
        let piece: RoomPiece?
        if let a = l.asks[week.key], let h = hs.first(where: { $0.id == a.habitID }) {
            let done = l.progress(a, today: week.adding(6))
            if a.done, let p = a.piece {
                add("You \(h.didIt) \(done == 1 ? "once" : "\(done) times"), so I got my \(p.thing). \(Journal.pick(["I've been admiring it.", "I've been using it. Mostly to sit near.", "It's perfect. I've told the plant."], week, "got"))", from: h)
                piece = p
            } else if a.done {
                add("You \(h.didIt) \(done) times, like I asked. I didn't need anything. I just like watching you do it.", from: h)
                piece = nil
            } else if let p = a.piece {
                ps.append("The \(p.thing) didn't happen. I'm not upset. I'll ask again. I'm patient. Mostly.")
                piece = nil
            } else { piece = nil }
        } else { piece = nil }

        // 3. the weak spot
        // the weak spot: a habit done on under half the days, preferring one you did at least once (one you
        // never do this week is likelier a habit you don't care about than a weak spot)
        // Walking and sleep get a closer eye: three short days is enough to count, and they come first.
        let watched: (Habit) -> Bool = { $0.source == .steps || $0.source == .sleepHours }
        let lows = hs.filter { full($0).count * 2 < days.count || (watched($0) && days.count - full($0).count >= 3) }
        let tried = lows.filter { !full($0).isEmpty }
        let pool = tried.isEmpty ? lows : tried
        if let weak = (pool.contains(where: watched) ? pool.filter(watched) : pool).min(by: { (full($0).count, Journal.dice(week, $0.id, 89)) < (full($1).count, Journal.dice(week, $1.id, 89)) }) {
            let n = full(weak).count, short = days.count - n
            let t = weak.target.formatted(.number.precision(.fractionLength(0...1)))
            let fact: String
            switch weak.source {
            case .sleepHours: fact = "Sleep was the weak spot: \(short) \(short == 1 ? "night" : "nights") under \(t) hours."
            case .steps: fact = "Walking was the weak spot: \(n) of \(days.count) days."
            default: fact = "\(Journal.gerund(weak).prefix(1).uppercased() + Journal.gerund(weak).dropFirst()) was the weak spot: \(n) of \(days.count) days."
            }
            // how it compares with the week before, for walking and sleep
            let before = (0..<7).map { week.adding($0 - 7) }.filter { $0 >= l.started && !l.isRestDay($0) }
            let doneBefore = before.filter { l.completion(weak, on: $0) >= 1 }.count
            let shortBefore = before.count - doneBefore
            var trend = ""
            if watched(weak), before.count >= 5 {
                if weak.source == .sleepHours {
                    if short > shortBefore { trend = " Up from \(shortBefore) the week before." }
                    else if short < shortBefore { trend = " Down from \(shortBefore) the week before, for what it's worth." }
                } else {
                    if n < doneBefore { trend = " Down from \(doneBefore) the week before." }
                    else if n > doneBefore { trend = " Up from \(doneBefore) the week before, for what it's worth." }
                }
            }
            let comment: String
            switch weak.meter {
            case .rest: comment = "I'm not saying anything. The bed is saying it. Pick one night this week to turn in early?"
            case .energy: comment = "My bowl has opinions. A short walk most days would quiet it down."
            case .spirit: comment = "The plant noticed. Plants notice."
            case .focus: comment = "The desk is a situation."
            }
            add("\(fact)\(trend) \(comment)", from: weak)
        }

        // 4. good days against last week
        let good = days.filter { l.goodDays.contains($0.key) || (l.dayCompletion(on: $0) ?? 0) >= 0.5 }.count
        let last = (0..<7).map { week.adding($0 - 7) }.filter { l.goodDays.contains($0.key) }.count
        let cmp = good > last ? "up from \(last)." : good == last ? "same as last week." : "down from \(last). Weeks are like that."
        ps.append("\(good) good \(good == 1 ? "day" : "days"), \(cmp)")

        // 5. next week: his ask, made now so it matches
        let next = week.adding(7)
        if l.asks[next.key] == nil, let a = Ledger.choose(l, week: next) { l.asks[next.key] = a }
        if let a = l.asks[next.key], let h = hs.first(where: { $0.id == a.habitID }) {
            let what = a.piece.map { p -> String in
                let t = p.thing, article = t.hasSuffix("s") ? "some" : (["a", "e", "i", "o", "u"].contains(t.prefix(1)) ? "an" : "a")
                return p == .titleBlock ? "Next week I'd like to sign the drawing." : "Next week I'd like \(article) \(t)."
            } ?? "Next week I don't need anything. Humour me anyway."
            let unit = h.source == .sleepHours ? (a.times == 1 ? "night" : "nights") : (a.times == 1 ? "day" : "days")
            add("\(what) \(a.times) \(unit) of \(Journal.gerund(h)) should do it.", from: h)
        }
        return Letter(week: week.key, paragraphs: ps, piece: piece, health: health.isEmpty ? nil : health)
    }
}
