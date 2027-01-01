import XCTest
@testable import FoxBuddyKit

final class AskJournalTests: XCTestCase {
    let d = { (k: String) in Day(key: k)! }

    func testWeeks() {
        XCTAssertEqual(d("2026-12-29").weekStart(), d("2026-12-28"))   // Tuesday -> Monday
        XCTAssertEqual(d("2026-12-28").weekStart(), d("2026-12-28"))   // Monday
        XCTAssertEqual(d("2027-01-03").weekStart(), d("2026-12-28"))   // Sunday belongs to the week before it
        XCTAssertEqual(d("2026-12-29").weekdayName(), "Tuesday")
    }

    func testTheAsk() {
        var l = Ledger(started: d("2026-11-01"))
        // two weeks before: walking most days, reading on 2 days, family never
        for i in 0..<14 {
            let day = d("2026-12-14").adding(i)
            l.set("steps", on: day, to: 9000); l.set("sleep", on: day, to: 8); l.set("water", on: day, to: 6); l.set("exercise", on: day, to: 40)
            if i % 7 == 2 { l.set("read", on: day, to: 1) }
        }
        let a = try! XCTUnwrap(l.ask(for: d("2026-12-29")))
        XCTAssertEqual(a.week, "2026-12-28")
        XCTAssertEqual(a.habitID, "read")                               // the weakest that's been done at all
        XCTAssertEqual(a.times, 2)                                      // a little more than usual (once a week)
        XCTAssertEqual(a.piece, .floorboards)
        XCTAssertEqual(l.ask(for: d("2027-01-02")), a)                  // the same all week
        XCTAssertEqual(Habit.starters.first { $0.id == "read" }!.askLine(2), "Read on 2 days")
        XCTAssertEqual(RoomPiece.lamp.wish, "He'd like a reading lamp")

        // reached: the next piece comes early, once
        XCTAssertFalse(l.updateAsk(today: d("2026-12-29")))
        l.set("read", on: d("2026-12-28"), to: 1); l.set("read", on: d("2026-12-29"), to: 1)
        let before = l.builtCount()
        XCTAssertTrue(l.updateAsk(today: d("2026-12-29")))
        XCTAssertEqual(l.builtCount(), before + 1)
        XCTAssertFalse(l.updateAsk(today: d("2026-12-29")))
        l.set("read", on: d("2026-12-29"), to: 0)                       // taken back: it stays reached
        XCTAssertTrue(l.asks["2026-12-28"]!.done)
        XCTAssertEqual(l.builtPieces.first, .floorboards)
    }

    func testRoomCountsBothWays() {
        var l = Ledger(started: d("2026-01-01"))
        l.goodDays = Set((0..<8).map { d("2026-01-01").adding($0).key })
        XCTAssertEqual(l.builtCount(), 2)                               // 3 and 7 good days
        XCTAssertEqual(l.goodDaysToNextPiece, 6)                        // the rug at 14
        l.asks["2026-01-05"] = Ask(week: "2026-01-05", habitID: "read", times: 2, piece: .rug, done: true)
        XCTAssertEqual(l.builtPieces, [.floorboards, .frame, .rug])
        XCTAssertEqual(l.nextPiece, .curtains)
        XCTAssertEqual(l.goodDaysToNextPiece, 6)                        // the next one by good days alone
        l.goodDays = Set((0..<200).map { d("2026-01-01").adding($0).key })
        XCTAssertEqual(l.builtCount(), RoomPiece.allCases.count)        // never more than the room has
        XCTAssertNil(l.nextPiece)
    }

    func testJournal() {
        var l = Ledger(started: d("2026-12-01"))
        let today = d("2026-12-29")
        XCTAssertEqual(Journal.entry(Ledger(started: today), on: today, hour: 9).text, "First page. I've got a good feeling about this.")
        // nothing yet this morning: it's about yesterday
        l.set("steps", on: today.adding(-1), to: 14000)
        let morning = Journal.entry(l, on: today, hour: 8)
        XCTAssertTrue(Journal.strong(Habit.starters[0]).contains { morning.text.hasPrefix($0) }, morning.text)
        XCTAssertEqual(Journal.entry(l, on: today, hour: 8), morning)   // the same every time
        // later, about today
        l.set("read", on: today, to: 1)
        let later = Journal.entry(l, on: today, hour: 15, find: Find.all.first { $0.id == "acorn" })
        XCTAssertTrue(later.text.contains("Found an acorn by the rug."), later.text)
        l.setRestDay(today, true)
        XCTAssertTrue(Journal.entry(l, on: today, hour: 15).text.hasPrefix("Rest day."))
        XCTAssertFalse(Journal.entries(l, before: today, count: 5).isEmpty)
    }

    func testNotable() {
        var l = Ledger(started: d("2026-08-03"))
        let today = d("2026-12-29")
        // walking on 2 days a week since August, then this week on 6
        var day = l.started
        while day <= today {
            let recent = day > today.adding(-7)
            if recent ? day != today.adding(-3) : ["Monday", "Thursday"].contains(day.weekdayName()) { l.set("steps", on: day, to: 9000) }
            day = day.adding(1)
        }
        let n = Journal.notable(l, on: today)
        XCTAssertTrue(n?.hasPrefix("Best week of walking") ?? false, n ?? "nil")
        // three Tuesdays in a row without water, said on a Tuesday
        var w = Ledger(started: d("2026-11-01"))
        var x = w.started
        while x < today { if x.weekdayName() != "Tuesday" { w.set("water", on: x, to: 6) }; w.set("read", on: x, to: 1); x = x.adding(1) }
        XCTAssertEqual(Journal.notable(w, on: today, hour: 10), "Third Tuesday in a row without water. Tuesdays, huh.")
        XCTAssertNil(Journal.notable(w, on: today, hour: 21))           // too late in the day to be useful
    }

    func testLetter() {
        var l = Ledger(started: d("2026-12-01"))
        let week = d("2026-12-21")
        for i in 0..<7 {
            let day = week.adding(i)
            if i != 3 { l.set("steps", on: day, to: 9000) }             // every day but Thursday
            l.set("sleep", on: day, to: i < 5 ? 6 : 8)                  // five short nights
            if i % 2 == 0 { l.set("read", on: day, to: 1) }
        }
        l.asks[week.key] = Ask(week: week.key, habitID: "read", times: 4, piece: .lamp, done: true)
        XCTAssertEqual(l.letterWeek(today: d("2026-12-27"), hour: 12), d("2026-12-14"))   // Sunday morning: still last week's
        XCTAssertEqual(l.letterWeek(today: d("2026-12-27"), hour: 18), week)
        let letter = try! XCTUnwrap(l.letter(today: d("2026-12-27"), hour: 18))
        let text = letter.paragraphs.joined(separator: "\n")
        XCTAssertTrue(text.contains("You walked every day but Thursday"), text)
        XCTAssertTrue(text.contains("so I got my reading lamp"), text)
        XCTAssertTrue(text.contains("Sleep was the weak spot: 5 nights under 7 hours."), text)
        XCTAssertTrue(text.contains("Pick one night this week to turn in early?"), text)
        XCTAssertTrue(text.contains("Next week I'd like"), text)
        XCTAssertNotNil(l.asks["2026-12-28"])                           // next week's ask, made to match the letter
        XCTAssertEqual(letter.piece, .lamp)
        XCTAssertEqual(l.letter(today: d("2026-12-28"), hour: 9), letter) // written once
        // its Health paragraphs stay out of the iCloud copy
        let backed = l.withoutHealthNumbers.letters[week.key]!
        XCTAssertFalse(backed.paragraphs.joined().contains("walked"))
        XCTAssertFalse(backed.paragraphs.joined().contains("Sleep"))
        XCTAssertTrue(backed.paragraphs.joined().contains("reading lamp"))
        XCTAssertEqual(l.merged(with: l.withoutHealthNumbers).letters[week.key], letter)   // the fuller copy wins
    }
}
