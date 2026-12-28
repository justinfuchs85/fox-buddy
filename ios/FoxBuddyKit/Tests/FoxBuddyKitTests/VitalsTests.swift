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
