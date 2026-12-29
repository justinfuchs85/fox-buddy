import XCTest
@testable import FoxBuddyKit

final class BackupTests: XCTestCase {
    let today = Day(key: "2026-12-29")!

    func old() -> Ledger {
        var l = Ledger(started: today.adding(-200))
        l.habits.append(Habit(id: "stretch", name: "Stretch", meter: .energy, source: .tap, target: 1, symbol: "figure.cooldown"))
        l.habitsChanged = Date(timeIntervalSince1970: 1_800_000_000)
        for back in 1...200 { for h in l.habits { l.set(h.id, on: today.adding(-back), to: h.target) } }
        l.recordProgress(today: today)
        return l
    }

    func testRestoreOntoANewPhone() {
        let backup = old(), fresh = Ledger(started: today)
        XCTAssertFalse(fresh.hasHistory)
        let m = fresh.merged(with: backup)
        XCTAssertEqual(m.habits.map(\.id), backup.habits.map(\.id))   // your list, not the starters
        XCTAssertEqual(m.goodDays, backup.goodDays)
        XCTAssertEqual(m.pages, backup.pages)
        XCTAssertEqual(m.started, backup.started)
        XCTAssertTrue(m.hasHistory)
        // and the other way round gives the same den
        XCTAssertEqual(backup.merged(with: fresh).goodDays, backup.goodDays)
        XCTAssertEqual(backup.merged(with: fresh).habits.map(\.id), backup.habits.map(\.id))
    }

    func testKeepsTheMost() {
        var a = Ledger(started: today.adding(-3)), b = Ledger(started: today.adding(-5))
        a.set("water", on: today, to: 4); b.set("water", on: today, to: 2)
        b.set("read", on: today, to: 1)
        a.goodDays = ["2026-12-27"]; b.goodDays = ["2026-12-26"]
        a.setRestDay(today.adding(-1), true)
        let m = a.merged(with: b)
        XCTAssertEqual(m.amount("water", on: today), 4)
        XCTAssertEqual(m.amount("read", on: today), 1)
        XCTAssertEqual(m.goodDays, ["2026-12-26", "2026-12-27"])
        XCTAssertTrue(m.isRestDay(today.adding(-1)))
        XCTAssertEqual(m.started, today.adding(-5))
    }

    func testNewerHabitListWinsWhole() {
        var a = old(), b = old()
        b.habits.removeAll { $0.id == "stretch" }                      // deleted on the newer side…
        b.habitsChanged = Date(timeIntervalSince1970: 1_900_000_000)
        XCTAssertFalse(a.merged(with: b).habits.contains { $0.id == "stretch" })   // …stays deleted
        XCTAssertFalse(b.merged(with: a).habits.contains { $0.id == "stretch" })
        XCTAssertEqual(Ledger().merged(with: Ledger()).habitsChanged, nil)
    }

    func testSealAndOpen() throws {
        let l = old(), key = DenBackup.newKey()
        let sealed = try DenBackup.seal(l, key: key)
        XCTAssertEqual(sealed.prefix(4), Data("FXB1".utf8))
        XCTAssertEqual(DenBackup.sealedWith(sealed), DenBackup.keyID(key))
        XCTAssertEqual(try DenBackup.open(sealed, key: key), l)
        XCTAssertThrowsError(try DenBackup.open(sealed, key: DenBackup.newKey())) { XCTAssertEqual($0 as? DenBackup.Problem, .otherKey) }
        var bent = sealed; bent[bent.count - 1] ^= 1
        XCTAssertThrowsError(try DenBackup.open(bent, key: key)) { XCTAssertEqual($0 as? DenBackup.Problem, .unreadable) }
        XCTAssertThrowsError(try DenBackup.open(Data("hello".utf8), key: key))
        // nothing readable in the sealed copy
        XCTAssertNil(String(data: sealed, encoding: .utf8)?.range(of: "stretch"))
        // a year and more of a den fits iCloud key-value storage (1 MB a key) with lots of room
        XCTAssertLessThan(sealed.count, 64 * 1024)
    }

    func testOwnFile() throws {
        let l = old()
        let file = try DenBackup.exportFile(l)
        XCTAssertNotNil(String(data: file, encoding: .utf8)?.range(of: "Stretch"))   // readable
        XCTAssertEqual(try DenBackup.importFile(file), l)
    }
}

final class WatchTests: XCTestCase {
    let today = Day(key: "2026-12-29")!

    func testWatchDenAndTaps() {
        var l = Ledger(started: today.adding(-10))
        l.set("water", on: today, to: 2); l.set("read", on: today, to: 1)
        var w = WatchDen.from(l, today: today, hour: 9)
        XCTAssertEqual(w.amount("water", today: today), 2)
        XCTAssertEqual(w.doneCount(today: today), 1)
        XCTAssertEqual(w.amount("water", today: today.adding(1)), 0)       // a new day: nothing yet
        XCTAssertLessThan(w.encoded()!.count, 8 * 1024)
        XCTAssertEqual(WatchDen.decode(w.encoded()!), w)

        let water = l.habits.first { $0.id == "water" }!, read = l.habits.first { $0.id == "read" }!
        let t1 = w.tap(water, today: today)
        XCTAssertEqual(t1.change, .addOne); XCTAssertEqual(w.amount("water", today: today), 3)
        let t2 = w.tap(read, today: today)
        XCTAssertEqual(t2.change, .set(0))

        // the phone logged two more glasses meanwhile: the queued "one more" adds to that, never resets it
        l.set("water", on: today, to: 4)
        XCTAssertTrue(WatchTap(t1.payload)!.apply(to: &l, today: today))
        XCTAssertEqual(l.amount("water", on: today), 5)
        XCTAssertTrue(WatchTap(t2.payload)!.apply(to: &l, today: today))
        XCTAssertEqual(l.amount("read", on: today), 0)
        // not for Health habits, deleted habits, or days outside the week
        XCTAssertFalse(WatchTap(habit: "steps", day: today, change: .addOne).apply(to: &l, today: today))
        XCTAssertFalse(WatchTap(habit: "gone", day: today, change: .addOne).apply(to: &l, today: today))
        XCTAssertFalse(WatchTap(habit: "water", day: today.adding(-9), change: .addOne).apply(to: &l, today: today))
        XCTAssertNil(WatchTap(["tap": "water"]))
    }
}

final class BackupHealthTests: XCTestCase {
    func testNoHealthNumbersInTheBackup() throws {
        let t = Day(key: "2026-12-29")!
        var l = Ledger(started: t.adding(-3))
        l.set("steps", on: t, to: 9000); l.set("sleep", on: t, to: 7); l.set("water", on: t, to: 3)
        l.goodDays = ["2026-12-28"]
        let b = l.withoutHealthNumbers
        XCTAssertEqual(b.amount("steps", on: t), 0)
        XCTAssertEqual(b.amount("sleep", on: t), 0)
        XCTAssertEqual(b.amount("water", on: t), 3)
        XCTAssertEqual(b.goodDays, l.goodDays)
        XCTAssertEqual(b.habits, l.habits)
        // and merging it back never wipes the phone's own Health numbers
        XCTAssertEqual(l.merged(with: b).amount("steps", on: t), 9000)
    }

    func testPagesLoseHealthLinesThenGetThemBack() {
        let today = Day(key: "2027-01-05")!
        var l = Ledger(started: Day(key: "2026-12-01")!)
        for d in 1...31 { let day = Day(key: String(format: "2026-12-%02d", d))!; for h in l.habits { l.set(h.id, on: day, to: h.target) } }
        l.recordProgress(today: today)
        let dec = l.pages["2026-12"]!
        XCTAssertTrue(dec.totals.contains { $0.habitID == "steps" })
        var restored = Ledger(started: today).merged(with: l.withoutHealthNumbers)
        XCTAssertFalse(restored.pages["2026-12"]!.totals.contains { $0.source != .tap })
        XCTAssertTrue(restored.pages["2026-12"]!.totals.contains { $0.habitID == "water" })
        // Health read again on the new phone
        for d in 1...31 { let day = Day(key: String(format: "2026-12-%02d", d))!; for h in l.habits where h.fromHealth { restored.set(h.id, on: day, to: h.target) } }
        XCTAssertTrue(restored.refillHealthTotals(today: today))
        XCTAssertEqual(Set(restored.pages["2026-12"]!.totals.map(\.habitID)), Set(dec.totals.map(\.habitID)))
        XCTAssertFalse(restored.refillHealthTotals(today: today))
    }
}

final class LatheTests: XCTestCase {
    func testShapesFitTheWood() {
        for s in Lathe.Shape.allCases {
            let p = s.profile
            XCTAssertEqual(p.count, Lathe.columns)
            XCTAssertTrue(p.allSatisfy { $0 > Lathe.minRadius && $0 < 1 }, s.rawValue)
            XCTAssertGreaterThan((p.max() ?? 0) - (p.min() ?? 0), 0.3, "\(s.rawValue) has a shape")
        }
    }

    func testCarvingOnlyTakesWoodAway() {
        var l = Lathe()
        XCTAssertEqual(l.match(Lathe.Shape.spindle.profile), 0)          // a log is nothing like it
        XCTAssertGreaterThan(l.carve(at: 0.5, depth: 0.4), 0)
        let after = l.radii
        XCTAssertEqual(l.carve(at: 0.5, depth: 0.7), 0)                  // can't put wood back
        XCTAssertEqual(l.radii, after)
        XCTAssertEqual(l.radii[Lathe.columns / 2], 0.4, accuracy: 0.05)
        XCTAssertEqual(l.radii[0], 1)                                     // the far end untouched
        l.carve(at: 0.1, depth: 0)
        XCTAssertGreaterThanOrEqual(l.radii.min()!, Lathe.minRadius)      // never parts in two
        l.carve(at: -1, depth: 0); l.carve(at: 2, depth: 0)               // off the ends: nothing
    }

    func testFollowingTheLineMatches() {
        for s in Lathe.Shape.allCases {
            var l = Lathe(), target = s.profile
            for i in 0..<Lathe.columns { l.carve(at: (Double(i) + 0.5) / Double(Lathe.columns), depth: target[i], width: 0.6) }
            XCTAssertGreaterThanOrEqual(l.match(target), 90, s.rawValue)
            var over = l
            for x in stride(from: 0.0, through: 1, by: 0.01) { over.carve(at: x, depth: 0) }
            XCTAssertLessThan(over.match(target), l.match(target))       // cutting past the line costs
        }
        XCTAssertTrue(Lathe.verdict(97, shape: .vase).contains("a vase"))
    }
}
