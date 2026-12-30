import Foundation

// The small, right-away things: how much of the next piece of his room is sketched in (every log draws a bit
// more), whether today has just become a good day, and what he says the moment you log something. The slow
// things (good days written down overnight, the weekly ask, the Sunday letter) still do the real counting;
// these only make it visible as it happens.

public extension Ledger {
    /// A good day: at least half the day's habits done, and not a rest day.
    func isGood(_ day: Day) -> Bool { !isRestDay(day) && (dayCompletion(on: day) ?? 0) >= 0.5 }

    /// The next piece of his room and how much of it is sketched in so far (0 up to, never quite, 1): the good
    /// days kept toward it, plus today's share of a good day. It's only drawn in for real once the good day is
    /// written down (or the week's ask brings it sooner). nil when the room is finished.
    func sketch(today: Day) -> (piece: RoomPiece, drawn: Double)? {
        guard let piece = nextPiece, piece != .titleBlock else { return nil }
        let all = RoomPiece.allCases, byDays = RoomPiece.built(by: goodDays.count).count
        guard byDays < all.count else { return nil }
        let from = byDays > 0 ? all[byDays - 1].goodDays : 0, to = all[byDays].goodDays
        let kept = Double(max(0, goodDays.count - from))
        let todayShare = goodDays.contains(today.key) || isRestDay(today) ? 0 : min(1, (dayCompletion(on: today) ?? 0) / 0.5)
        return (piece, min(0.96, (kept + todayShare) / Double(max(1, to - from))))
    }
}

public extension Journal {
    /// His line in the den the moment you log something (he's in the third person there). A different one
    /// for each glass, so ticking off water doesn't read the same six times.
    static func aside(_ h: Habit, in l: Ledger, on day: Day) -> String {
        let full = l.completion(h, on: day) >= 1, salt = h.id + String(Int(l.amount(h.id, on: day)))
        let lines: [String]
        switch (h.source, h.id) {
        case (.steps, _): lines = ["A walk. He trotted along. On the spot, but still.", "Steps. He's pacing the rug in support."]
        case (.exerciseMinutes, _): lines = ["Exercise. He did two squats and sat down.", "A workout. He's calling his squats a workout too."]
        case (.sleepHours, _): lines = ["Sleep, logged. He's eyeing the bed now.", "A night's sleep. He yawned just thinking about it."]
        case (_, "water"):
            lines = full ? ["That's all your water. The plant's thrilled.", "Every glass. The plant would like to thank you."]
                         : ["Another glass. The plant noticed.", "Water. He watched the plant drink it.", "One more. The plant sat up a bit.",
                            "Water, logged. He licked his lips, for some reason."]
        case (_, "read"): lines = ["Reading. He read a page too. Over your shoulder.", "A book. He's pretending he understood it."]
        case (_, "family"): lines = ["Family time. He's blushing, for some reason.", "Family. He'd have liked an invite."]
        default:
            lines = full ? ["\(h.name), done. He nodded at it.", "\(h.name). He looked very approving."]
                         : ["Some \(h.name.lowercased()). He noticed.", "A bit more \(h.name.lowercased()). He nodded."]
        }
        return pick(lines, day, salt)
    }

    /// The day just became a good one.
    static func goodDayAside(_ day: Day) -> String {
        pick(["That's a good day. He's settling in.", "A good day, just now. He's putting his feet up.",
              "That makes it a good day. He sat back and took it in."], day, "good")
    }

    /// What his journal says first after you log something today: the habit itself, in his own words.
    static func justNow(_ h: Habit, in l: Ledger, on day: Day) -> String {
        if l.completion(h, on: day) >= 1 { return pick(strong(h), day, h.id) }
        let salt = h.id + String(Int(l.amount(h.id, on: day)))
        switch (h.source, h.id) {
        case (.steps, _): return pick(["You're out walking. I'm pacing the rug to keep up.", "Some walking so far. I've done a lap of the rug."], day, salt)
        case (.exerciseMinutes, _): return pick(["Some exercise in. I did a stretch. One.", "You've started moving. I've started watching."], day, salt)
        case (.sleepHours, _): return pick(["Some sleep. The bed would like the rest of it.", "A bit of sleep. The bed says it's a start."], day, salt)
        case (_, "water"): return pick(["Another glass. I heard it. The plant heard it too.", "More water. The plant perked up. So did I.",
                                        "One more glass. I'm keeping count. Roughly."], day, salt)
        default: return pick(["Some \(h.name.lowercased()) done. More coming, I assume.", "A bit of \(h.name.lowercased()). I wrote it down."], day, salt)
        }
    }

    /// The line his journal adds once today counts as a good day.
    static func goodDayLine(_ day: Day) -> String {
        pick(["That makes it a good day. I'm putting my feet up.", "It counts as a good day now. I've written it down.",
              "A good day. I'll draw a bit more of the room tonight."], day, "goodline")
    }
}
