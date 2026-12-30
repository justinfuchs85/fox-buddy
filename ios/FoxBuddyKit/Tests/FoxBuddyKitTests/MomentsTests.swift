import XCTest
@testable import FoxBuddyKit

final class MomentsTests: XCTestCase {
    func day(_ k: String) -> Day { Day(key: k)! }

    /// Half the active habits done on a day: a good day.
    func makeGood(_ l: inout Ledger, _ d: Day) {
        let hs = l.activeHabits
        for h in hs.prefix((hs.count + 1) / 2) { l.set(h.id, on: d, to: h.target) }
    }

    func testGoodDay() {
        var l = Ledger(started: day("2026-12-01"))
        let t = day("2026-12-29")
        XCTAssertFalse(l.isGood(t))
        makeGood(&l, t)
        XCTAssertTrue(l.isGood(t))
        l.setRestDay(t, true)
        XCTAssertFalse(l.isGood(t))
    }

    func testSketchGrowsWithEachLog() {
        var l = Ledger(started: day("2026-12-01"))
        let t = day("2026-12-29")
        // nothing yet: the floorboards (3 good days), not started
        XCTAssertEqual(l.sketch(today: t)?.piece, .floorboards)
        XCTAssertEqual(l.sketch(today: t)?.drawn ?? -1, 0, accuracy: 1e-9)
        // one log today: a little drawn
        let water = l.activeHabits.first { $0.id == "water" }!
        l.set("water", on: t, to: 1)
        let one = l.sketch(today: t)!.drawn
        XCTAssertGreaterThan(one, 0)
        l.set("water", on: t, to: 2)
        XCTAssertGreaterThan(l.sketch(today: t)!.drawn, one)          // every glass draws a bit more
        // a good day today counts as a whole good day's share
        makeGood(&l, t)
        XCTAssertEqual(l.sketch(today: t)!.drawn, 1.0 / 3, accuracy: 1e-9)
        // two good days kept, today good too: nearly there, but never finished until it's written down
        l.goodDays = [t.adding(-2).key, t.adding(-1).key]
        XCTAssertEqual(l.sketch(today: t)!.drawn, 0.96, accuracy: 1e-9)
        // three kept: the floorboards are built, and the frame (7) is a quarter of the way from 3, plus today
        l.goodDays.insert(t.adding(-3).key)
        let s = l.sketch(today: t)!
        XCTAssertEqual(s.piece, .frame)
        XCTAssertEqual(s.drawn, 1.0 / 4, accuracy: 1e-9)
        _ = water
    }

    func testAsides() {
        var l = Ledger(started: day("2026-12-01"))
        let t = day("2026-12-29")
        let water = l.activeHabits.first { $0.id == "water" }!
        var seen = Set<String>()
        for n in 1...5 { l.set("water", on: t, to: Double(n)); seen.insert(Journal.aside(water, in: l, on: t)) }
        XCTAssertGreaterThan(seen.count, 1)                              // not the same line every glass
        l.set("water", on: t, to: water.target)
        XCTAssertTrue(Journal.aside(water, in: l, on: t).contains("plant"))
        XCTAssertEqual(Journal.aside(water, in: l, on: t), Journal.aside(water, in: l, on: t))   // and steady
        XCTAssertFalse(Journal.goodDayAside(t).isEmpty)
    }

    func testJournalNoticesTheLatestLog() {
        var l = Ledger(started: day("2026-12-01"))
        let t = day("2026-12-29")
        l.set("read", on: t, to: 1)
        let before = Journal.entry(l, on: t, hour: 15)
        l.set("water", on: t, to: 1)
        let after = Journal.entry(l, on: t, hour: 15, latest: "water")
        XCTAssertNotEqual(before.text, after.text)
        XCTAssertTrue(after.text.lowercased().contains("glass") || after.text.lowercased().contains("water"), after.text)
        // a good day: he says so
        makeGood(&l, t)
        let good = Journal.entry(l, on: t, hour: 15, latest: "water")
        XCTAssertTrue(["good day", "It counts"].contains { good.text.contains($0) }, good.text)
        // a habit logged but taken back to nothing: back to the usual entry
        l.set("water", on: t, to: 0)
        XCTAssertEqual(Journal.entry(l, on: t, hour: 15, latest: "water").text, Journal.entry(l, on: t, hour: 15).text)
        // the morning, nothing logged today: still about yesterday, whatever `latest` says
        var m = Ledger(started: day("2026-12-01"))
        m.set("steps", on: t.adding(-1), to: 14000)
        XCTAssertEqual(Journal.entry(m, on: t, hour: 8, latest: "water"), Journal.entry(m, on: t, hour: 8))
    }

    func testWidgetFacts() {
        var l = Ledger(started: day("2026-12-01"))
        let t = day("2026-12-29"), n = l.activeHabits.count
        XCTAssertEqual(l.goodDayNeed(on: t), Int((Double(n) / 2).rounded(.up)))
        XCTAssertEqual(l.doneToday(t).done, 0)
        makeGood(&l, t)
        XCTAssertEqual(l.goodDayNeed(on: t), 0)
        XCTAssertGreaterThan(l.doneToday(t).done, 0)
        XCTAssertEqual(l.weekMark(t, today: t), "good")
        l.setRestDay(t.adding(-1), true)
        XCTAssertEqual(l.weekMark(t.adding(-1), today: t), "rest")
        // next up: a tap habit that isn't done, and this week's ask first
        var m = Ledger(started: day("2026-12-01"))
        let first = m.nextUp(today: t)
        XCTAssertNotNil(first)
        XCTAssertEqual(first?.source, .tap)
        m.asks[t.weekStart().key] = Ask(week: t.weekStart().key, habitID: "family", times: 2, piece: nil, done: false)
        XCTAssertEqual(m.nextUp(today: t)?.id, "family")
        for h in m.activeHabits where h.source == .tap { m.set(h.id, on: t, to: h.target) }
        XCTAssertNil(m.nextUp(today: t))
    }

    func testWatchGetsTheWeekAndTheCount() throws {
        var l = Ledger(started: day("2026-12-01"))
        let t = day("2026-12-29")
        makeGood(&l, t.adding(-1))
        let w = WatchDen.from(l, today: t, hour: 12)
        XCTAssertEqual(w.week?.count, 7)
        XCTAssertEqual(w.week?[5], "good")
        XCTAssertEqual(w.need, l.goodDayNeed(on: t))
        XCTAssertEqual(w.goodDayNeed(today: t), l.goodDayNeed(on: t))
        // a den from an older iPhone app (no week, no count) still opens
        var old = try JSONSerialization.jsonObject(with: w.encoded()!) as! [String: Any]
        old["week"] = nil; old["need"] = nil
        let d = WatchDen.decode(try JSONSerialization.data(withJSONObject: old))
        XCTAssertNotNil(d)
        XCTAssertNil(d?.week)
    }
}
