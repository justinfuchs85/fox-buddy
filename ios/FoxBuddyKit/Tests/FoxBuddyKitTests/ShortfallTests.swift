import XCTest
@testable import FoxBuddyKit

final class ShortfallTests: XCTestCase {
    let d = { (k: String) in Day(key: k)! }
    let today = Day(key: "2026-12-29")!

    func testAWeekOfShortNightsGetsMentioned() {
        var l = Ledger(started: d("2026-12-01"))
        for i in 0..<7 { l.set("sleep", on: today.adding(-i), to: i % 2 == 0 ? 5 : 8) }   // 4 short nights
        let s = Journal.shortfall(l, on: today, about: today, hour: 9)
        XCTAssertNotNil(s)
        XCTAssertTrue(s!.contains("night") || s!.contains("bed"), s!)
        XCTAssertTrue(Journal.entry(l, on: today, hour: 9).text.contains(s!))
    }

    func testOneShortWalkYesterday() {
        var l = Ledger(started: d("2026-12-01"))
        for i in 2..<8 { l.set("steps", on: today.adding(-i), to: 9000) }
        l.set("steps", on: today.adding(-1), to: 1500)
        let s = try! XCTUnwrap(Journal.shortfall(l, on: today, about: today, hour: 12))
        XCTAssertTrue(s.lowercased().contains("yesterday"), s)
    }

    func testTheEveningNudge() {
        var l = Ledger(started: d("2026-12-01"))
        for i in 1..<8 { l.set("steps", on: today.adding(-i), to: 9000) }
        l.set("steps", on: today, to: 2000)
        XCTAssertNil(Journal.shortfall(l, on: today, about: today, hour: 13))         // too early to say
        XCTAssertNotNil(Journal.shortfall(l, on: today, about: today, hour: 18))
        XCTAssertNil(Journal.shortfall(l, on: today, about: today, hour: 22))         // too late to help
    }

    func testMissingDataIsntAShortDay() {
        var l = Ledger(started: d("2026-12-01"))
        for i in 0..<7 where i % 3 == 0 { l.set("sleep", on: today.adding(-i), to: 8) }  // Watch off most nights
        XCTAssertNil(Journal.shortfall(l, on: today, about: today, hour: 9))
        XCTAssertNil(Journal.shortfall(Ledger(started: d("2026-12-01")), on: today, about: today, hour: 18))
    }

    func testNeverUnkind() {
        let words = ["lazy", "fail", "should have", "disappoint", "you're bad", "shame", "terrible"]
        var l = Ledger(started: d("2026-12-01"))
        for i in 0..<7 { l.set("sleep", on: today.adding(-i), to: 4); l.set("steps", on: today.adding(-i), to: 800) }
        for day in (0..<30).map({ today.adding($0) }) {
            for hour in [9, 18] {
                guard let s = Journal.shortfall(l, on: day, about: day, hour: hour) else { continue }
                for w in words { XCTAssertFalse(s.lowercased().contains(w), s) }
            }
        }
    }

    func testTheLetterComparesWalkingWithTheWeekBefore() {
        var l = Ledger(started: d("2026-12-01"))
        let week = d("2026-12-21")
        for i in 0..<7 {
            l.set("steps", on: week.adding(i - 7), to: 9000)                      // every day the week before
            l.set("steps", on: week.adding(i), to: i < 4 ? 9000 : 3000)          // 4 of 7 this week
            l.set("sleep", on: week.adding(i), to: 8); l.set("sleep", on: week.adding(i - 7), to: 8)
        }
        let text = try! XCTUnwrap(l.letter(today: d("2026-12-27"), hour: 18)).paragraphs.joined(separator: "\n")
        XCTAssertTrue(text.contains("Walking was the weak spot: 4 of 7 days. Down from 7 the week before."), text)
    }
}
