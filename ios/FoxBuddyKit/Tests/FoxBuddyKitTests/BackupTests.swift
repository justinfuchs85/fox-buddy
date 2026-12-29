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
