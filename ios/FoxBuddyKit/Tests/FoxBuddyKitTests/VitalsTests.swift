import XCTest
@testable import FoxBuddyKit

final class VitalsTests: XCTestCase {
    let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    func day(_ k: String) -> Day { Day(key: k)! }

    func testOneFullDayFromTheFloorGetsMostOfTheWayBack() {
        let v = VitalsEngine.step(VitalsEngine.floor, score: 1)
        XCTAssertGreaterThan(v, 0.8)
    }
    func testAMissedDayIsADipNotACliff() {
        XCTAssertEqual(VitalsEngine.step(0.9, score: 0), 0.9 * VitalsEngine.fade, accuracy: 1e-9)
        var v = 0.9
        for _ in 0..<60 { v = VitalsEngine.step(v, score: 0) }
        XCTAssertEqual(v, VitalsEngine.floor, accuracy: 1e-9)             // never zero
    }
    func testSteadyFullDaysHoldHimHigh() {
        var v = 0.5
        for _ in 0..<60 { v = VitalsEngine.step(v, score: 1) }
        XCTAssertGreaterThan(v, 0.94); XCTAssertLessThanOrEqual(v, 1)
    }
    func testMoreThanAFullDayCountsOnce() {
        var l = Ledger(started: day("2026-12-01"))
        l.set("steps", on: day("2026-12-01"), to: 25000)
        let steps = l.habits.first { $0.id == "steps" }!
        XCTAssertEqual(l.completion(steps, on: day("2026-12-01")), 1)
    }
    func testRestDayHoldsHimWhereHeWas() {
        var l = Ledger(habits: [Habit.starters[0]], started: day("2026-12-01"))
        l.set("steps", on: day("2026-12-01"), to: 8000)
        let before = VitalsEngine.vitals(l, on: day("2026-12-01"))[.energy]!
        l.setRestDay(day("2026-12-02"), true)
        XCTAssertEqual(VitalsEngine.vitals(l, on: day("2026-12-02"))[.energy]!, before, accuracy: 1e-9)
    }
    func testMetersWithoutHabitsAreLeftOut() {
        let v = VitalsEngine.vitals(Ledger(started: day("2026-12-01")), on: day("2026-12-03"))
        XCTAssertNil(v[.focus])                      // no Focus habits in the starters
        XCTAssertEqual(Set(v.meters), [.energy, .rest, .spirit])
    }
    func testHalfDoneCountsHalf() {
        var l = Ledger(started: day("2026-12-01"))
        l.set("steps", on: day("2026-12-01"), to: 8000)        // walk done, exercise not: energy day is half full
        XCTAssertEqual(VitalsEngine.dayScore(l, meter: .energy, on: day("2026-12-01"))!, 0.5, accuracy: 1e-9)
    }
    func testLooks() {
        XCTAssertEqual(FoxLook.from(Vitals([.energy: 0.9, .rest: 0.9]), hour: 12).mood, "awake")
        XCTAssertEqual(FoxLook.from(Vitals([.energy: 0.9, .rest: 0.2]), hour: 12).low, .rest)
        XCTAssertEqual(FoxLook.from(Vitals([.energy: 0.9]), hour: 23).mood, "night")
    }
}

final class LedgerTests: XCTestCase {
    func day(_ k: String) -> Day { Day(key: k)! }

    func testTapsCycleAndToggle() {
        var l = Ledger(started: day("2026-12-01"))
        let read = l.habits.first { $0.id == "read" }!, water = l.habits.first { $0.id == "water" }!
        l.tapCycle(read, on: day("2026-12-01")); XCTAssertEqual(l.amount("read", on: day("2026-12-01")), 1)
        l.tapCycle(read, on: day("2026-12-01")); XCTAssertEqual(l.amount("read", on: day("2026-12-01")), 0)
        for _ in 0..<6 { l.tapCycle(water, on: day("2026-12-01")) }
        XCTAssertEqual(l.amount("water", on: day("2026-12-01")), 6)
        l.tapCycle(water, on: day("2026-12-01")); XCTAssertEqual(l.amount("water", on: day("2026-12-01")), 0)
    }
    func testStreakSkipsRestDaysAndCountsYesterdayWhenTodayIsntDoneYet() {
        var l = Ledger(started: day("2026-12-01"))
        let read = l.habits.first { $0.id == "read" }!
        for d in ["2026-12-01", "2026-12-02", "2026-12-04"] { l.set("read", on: day(d), to: 1) }
        l.setRestDay(day("2026-12-03"), true)
        XCTAssertEqual(l.streak(read, today: day("2026-12-05")), 3)
        XCTAssertEqual(l.streak(read, today: day("2026-12-06")), 0)
    }
    func testDaysAndTheStoreRoundTrip() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let store = LedgerStore(url: url)
        store.update { $0.set("steps", on: Day(key: "2026-12-01")!, to: 4321); $0.setRestDay(Day(key: "2026-12-02")!, true) }
        let back = store.load()
        XCTAssertEqual(back.amount("steps", on: Day(key: "2026-12-01")!), 4321)
        XCTAssertTrue(back.isRestDay(Day(key: "2026-12-02")!))
        XCTAssertEqual(Day(key: "2026-12-31")!.adding(1).key, "2027-01-01")
        try? FileManager.default.removeItem(at: url)
    }
    func testTrimKeepsRecentDays() {
        var l = Ledger(started: day("2024-01-01"))
        l.set("steps", on: day("2024-01-02"), to: 1); l.set("steps", on: day("2026-12-01"), to: 1)
        l.trim(keeping: 30, today: day("2026-12-10"))
        XCTAssertNil(l.amounts["2024-01-02"]); XCTAssertNotNil(l.amounts["2026-12-01"])
    }
}

final class StreakTests: XCTestCase {
    func day(_ k: String) -> Day { Day(key: k)! }
    var read: Habit { Habit.starters.first { $0.id == "read" }! }

    func ledger(done: [Int], rest: [Int] = [], from start: String = "2026-11-01") -> Ledger {
        var l = Ledger(started: day(start))
        for n in done { l.set("read", on: day(start).adding(n), to: 1) }
        for n in rest { l.setRestDay(day(start).adding(n), true) }
        return l
    }

    func testCurrentAndBest() {
        let l = ledger(done: [0, 1, 2, 4, 5])           // day 3 missed, no freeze yet (need 7)
        let s = Streak.of(read, in: l, today: day("2026-11-06"))
        XCTAssertEqual(s.current, 2); XCTAssertEqual(s.best, 3)
    }
    func testTodayDoesntBreakItUntilItsOver() {
        let s = Streak.of(read, in: ledger(done: [0, 1, 2]), today: day("2026-11-04"))
        XCTAssertEqual(s.current, 3)
    }
    func testAFreezeCoversAMissedDay() {
        let l = ledger(done: Array(0..<7) + [8, 9])       // 7 in a row earns a freeze; day 7 missed
        let s = Streak.of(read, in: l, today: day("2026-11-10"))
        XCTAssertEqual(s.current, 9)
        XCTAssertEqual(s.frozen, [day("2026-11-08")])
        XCTAssertEqual(s.freezes, 0)
    }
    func testWithNoFreezesLeftItStartsAgain() {
        let l = ledger(done: Array(0..<7) + [9])         // days 7 and 8 missed: one freeze, then broken
        let s = Streak.of(read, in: l, today: day("2026-11-11"))
        XCTAssertEqual(s.current, 1); XCTAssertEqual(s.best, 7)
    }
    func testRestDaysDontBreakIt() {
        let s = Streak.of(read, in: ledger(done: [0, 1, 3], rest: [2]), today: day("2026-11-05"))
        XCTAssertEqual(s.current, 3)
    }
    func testFreezesTopOutAtTwoAndMilestones() {
        let s = Streak.of(read, in: ledger(done: Array(0..<30)), today: day("2026-11-30"))
        XCTAssertEqual(s.freezes, 2); XCTAssertEqual(s.milestones, [7, 30])
        let before = Streak.of(read, in: ledger(done: Array(0..<6)), today: day("2026-11-07"))
        let after = Streak.of(read, in: ledger(done: Array(0..<7)), today: day("2026-11-07"))
        XCTAssertEqual(Streak.newMilestone(before: before, after: after), 7)
    }
    func testCalendarEndsThisWeekAndMarksDays() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let l = ledger(done: [0, 2], from: "2026-12-01")
        let cal = l.calendar(read, weeks: 2, today: day("2026-12-03"), calendar: utc)    // a Thursday
        XCTAssertEqual(cal.count, 14)
        XCTAssertEqual(cal.first?.day.key, "2026-11-22")
        XCTAssertEqual(cal.first { $0.day.key == "2026-12-02" }?.kind, .missed)
        XCTAssertEqual(cal.first { $0.day.key == "2026-12-03" }?.kind, .done)
        XCTAssertEqual(cal.last?.kind, .before)
    }
    func testDenLevels() {
        XCTAssertEqual([0.1, 0.4, 0.7, 0.9].map(DenLevel.of), [0, 1, 2, 3])
    }

    func testGoodDays() {
        let utc = { () -> Calendar in var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
        let d = { (k: String) in Day(key: k)! }
        let a = Habit(id: "a", name: "A", meter: .spirit, source: .tap, target: 1, unit: "", symbol: "star.fill")
        let b = Habit(id: "b", name: "B", meter: .spirit, source: .tap, target: 1, unit: "", symbol: "star.fill")
        var l = Ledger(habits: [a, b], started: d("2026-12-01"))
        XCTAssertEqual(l.dayCompletion(on: d("2026-12-01")), 0)
        for k in ["2026-12-02", "2026-12-03", "2026-12-05"] { l.set("a", on: d(k), to: 1) }
        l.setRestDay(d("2026-12-04"), true)
        XCTAssertEqual(l.dayCompletion(on: d("2026-12-02")), 0.5)
        XCTAssertEqual(l.goodDayStreak(today: d("2026-12-06"), calendar: utc), 3)   // 5, (rest 4), 3, 2; today not yet
        l.set("a", on: d("2026-12-06"), to: 1)
        XCTAssertEqual(l.goodDayStreak(today: d("2026-12-06"), calendar: utc), 4)
        XCTAssertEqual(l.goodDayStreak(today: d("2026-12-08"), calendar: utc), 0)   // the 7th was missed
    }

    func testLongClock() throws {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let d = { (k: String) in Day(key: k)! }
        let a = Habit(id: "a", name: "A", meter: .spirit, source: .tap, target: 1, unit: "", symbol: "star.fill")
        var l = Ledger(habits: [a], started: d("2026-11-25"))
        for k in ["2026-11-25", "2026-11-26", "2026-11-28", "2026-12-01", "2026-12-02", "2026-12-03", "2026-12-04"] { l.set("a", on: d(k), to: 1) }
        l.setRestDay(d("2026-11-27"), true)
        l.set("a", on: d("2026-12-05"), to: 1)                      // today: not written down yet
        let new = l.recordProgress(today: d("2026-12-05"), calendar: utc)
        XCTAssertEqual(l.goodDays.count, 7)
        // seven good days draw two pieces, and that week's ask (A on 3 days) was reached, which draws the next early
        XCTAssertEqual(new, [.floorboards, .frame, .rug])
        XCTAssertEqual(l.asks.values.filter(\.done).count, 1)
        XCTAssertEqual(l.goodDayCount(today: d("2026-12-05")), 8)
        XCTAssertEqual(l.recordProgress(today: d("2026-12-05"), calendar: utc), [])   // nothing new the second time
        // November's page is written once November is over; December is "so far"
        let nov = try XCTUnwrap(l.pages["2026-11"])
        XCTAssertEqual(nov.goodDays, 3); XCTAssertEqual(nov.goodDaysSoFar, 3); XCTAssertEqual(nov.restDays, 1)
        XCTAssertEqual(nov.totals.first?.fullDays, 3)
        let book = l.sketchbook(today: d("2026-12-05"), calendar: utc)
        XCTAssertEqual(book.map(\.month), ["2026-12", "2026-11"])
        XCTAssertEqual(book[0].goodDays, 5); XCTAssertEqual(book[0].goodDaysSoFar, 8)
        // good days stay, even if the habit goes away later
        XCTAssertEqual(l.recordProgress(today: d("2026-12-06"), calendar: utc), [])
        XCTAssertEqual(l.goodDays.count, 8)
        l.habits = []
        l.recordProgress(today: d("2026-12-07"), calendar: utc)
        XCTAssertEqual(l.goodDays.count, 8)
        XCTAssertEqual(RoomPiece.next(after: 8), .rug)
        XCTAssertEqual(l.nextPiece, .curtains)                       // the rug came early, from the ask
        XCTAssertEqual(RoomPiece.built(by: 180).count, RoomPiece.allCases.count)
        XCTAssertEqual(Ledger.month(after: "2026-12"), "2027-01")
    }

    func testOldDenFileStillReads() throws {
        let old = #"{"habits":[],"amounts":{},"restDays":[],"started":"2026-12-01"}"#
        let l = try JSONDecoder().decode(Ledger.self, from: Data(old.utf8))
        XCTAssertEqual(l.goodDays, []); XCTAssertEqual(l.pages, [:])
        let again = try JSONDecoder().decode(Ledger.self, from: JSONEncoder().encode(l))
        XCTAssertEqual(again, l)
    }

    func testFinds() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        var d = Day(key: "2026-06-01")!
        var seen = Set<String>(), last = ""
        for _ in 0..<400 {
            let f = Find.of(d)
            XCTAssertEqual(f, Find.of(d))                         // same every time for a date
            XCTAssertNotEqual(f.id, last)                         // never twice running
            if f.id == "snow" { XCTAssertTrue(["12", "01", "02"].contains(String(d.key.dropFirst(5).prefix(2)))) }
            seen.insert(f.id); last = f.id
            d = d.adding(1, calendar: utc)
        }
        XCTAssertGreaterThan(seen.count, 15)
    }

    func testOneAway() {
        let d = Day(key: "2026-12-05")!
        let hs = (1...4).map { Habit(id: "h\($0)", name: "H", meter: .spirit, source: .tap, target: 1, unit: "", symbol: "star.fill") }
        var l = Ledger(habits: hs, started: d)
        XCTAssertFalse(l.oneAway(on: d))                          // 0 of 4: two away
        l.set("h1", on: d, to: 1)
        XCTAssertTrue(l.oneAway(on: d))                           // 1 of 4: one more makes half
        l.set("h2", on: d, to: 1)
        XCTAssertFalse(l.oneAway(on: d))                          // already good
        l.set("h2", on: d, to: 0); l.setRestDay(d, true)
        XCTAssertFalse(l.oneAway(on: d))                          // rest days are never nudged
    }

    func testUsageLog() {
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let t = { (s: String) in ISO8601DateFormatter().date(from: s)! }
        var log = UsageLog()
        log.add(.init(at: t("2026-12-28T07:10:00Z"), kind: .open, detail: "icon"))
        log.add(.init(at: t("2026-12-28T07:11:00Z"), kind: .close, seconds: 60))
        log.add(.init(at: t("2026-12-28T19:00:00Z"), kind: .open, detail: "notification:evening"))
        log.add(.init(at: t("2026-12-28T19:00:30Z"), kind: .close, seconds: 30))
        log.add(.init(at: t("2026-12-29T07:05:00Z"), kind: .open, detail: "widget"))
        log.add(.init(at: t("2026-12-29T07:06:00Z"), kind: .widgetLog, detail: "water"))
        let days = log.openDays(3, today: Day(key: "2026-12-29")!, calendar: utc)
        XCTAssertEqual(days.map(\.1), [0, 2, 1])
        XCTAssertEqual(log.opensByHour(calendar: utc)[7], 2)
        XCTAssertEqual(log.opensBySource()["notification:evening"], 1)
        XCTAssertEqual(log.medianSession, 60)
        XCTAssertTrue(log.csv().hasPrefix("time,event,detail,seconds\n"))
        XCTAssertEqual(log.csv().split(separator: "\n").count, 7)
    }

    func testMacLink() throws {
        let p = MacLink.Pairing.random()
        XCTAssertEqual(p.pair.count, 8); XCTAssertEqual(p.secret.count, 16)
        XCTAssertEqual(p.code.count, 29)                                   // 6 groups of 4, 5 dashes
        XCTAssertEqual(MacLink.Pairing(code: p.code.lowercased().replacingOccurrences(of: "-", with: " ")), p)
        XCTAssertNil(MacLink.Pairing(code: "ABCD-1234"))
        let read = Habit(id: "read", name: "Read", meter: .spirit, source: .tap, target: 1, unit: "", symbol: "book.fill")
        let steps = Habit(id: "steps", name: "Steps", meter: .energy, source: .steps, target: 8000, unit: "steps", symbol: "figure.walk")
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-12-29T15:00:00Z")!
        var l = Ledger(habits: [read, steps], started: Day(key: "2026-12-01")!)
        l.set("steps", on: Day(key: "2026-12-29")!, to: 9000)
        let s = MacLink.status(l, now: now, calendar: utc)
        XCTAssertEqual(s["day"] as? String, "2026-12-29")
        XCTAssertEqual(s["good"] as? Bool, true)
        let hs = try XCTUnwrap(s["habits"] as? [[String: Any]])
        XCTAssertNil(hs.first { $0["id"] as? String == "steps" }?["amount"])   // Health numbers stay on the phone
        XCTAssertEqual(hs.first { $0["id"] as? String == "read" }?["target"] as? Double, 1)
        XCTAssertNoThrow(try JSONSerialization.data(withJSONObject: s))
    }

    func testSudoku() {
        let day = Day(key: "2026-12-29")!
        for level in Sudoku.Level.allCases {
            let p = Sudoku.daily(day, level: level)
            XCTAssertEqual(p, Sudoku.daily(day, level: level))                 // the same every time for a date
            XCTAssertEqual(Sudoku.solutions(p.givens), 1)                     // exactly one answer
            XCTAssertTrue(Sudoku.conflicts(p.solution).isEmpty)
            XCTAssertFalse(p.solution.contains(0))
            for i in 0..<81 where p.givens[i] != 0 { XCTAssertEqual(p.givens[i], p.solution[i]) }
            let clues = p.givens.filter { $0 != 0 }.count
            XCTAssertGreaterThanOrEqual(clues, level.clues); XCTAssertLessThan(clues, level.clues + 12)
            XCTAssertTrue(p.solved(p.solution)); XCTAssertFalse(p.solved(p.givens))
        }
        XCTAssertNotEqual(Sudoku.daily(day, level: .gentle).solution, Sudoku.daily(day.adding(1), level: .gentle).solution)
        var g = Array(repeating: 0, count: 81); g[0] = 5; g[8] = 5
        XCTAssertEqual(Sudoku.conflicts(g), [0, 8])
    }

    func testMacLinkSealsTheStatus() throws {
        let p = MacLink.Pairing(pair: "ABCDEFGH", secret: "IJKLMNOPQRSTUVWX")
        let token = MacLink.authToken(p)
        XCTAssertEqual(token.count, 64); XCTAssertFalse(token.contains(p.secret))
        XCTAssertEqual(token, MacLink.authToken(p))                                   // the Mac makes the same one
        let sealed = try MacLink.seal(["day": "2026-12-29", "find": "a sock"], p)
        let stored = try XCTUnwrap(JSONSerialization.jsonObject(with: sealed) as? [String: Any])
        XCTAssertEqual(stored["v"] as? Int, 2)
        XCTAssertFalse(String(data: sealed, encoding: .utf8)!.contains("sock"))       // nothing readable on the relay
        XCTAssertEqual(MacLink.open(stored, p)?["find"] as? String, "a sock")
        XCTAssertNil(MacLink.open(stored, MacLink.Pairing(pair: "ABCDEFGH", secret: "AAAAAAAAAAAAAAAA")))
    }
}

