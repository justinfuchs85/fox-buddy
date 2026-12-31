import XCTest
@testable import FoxBuddyKit

final class ShareTextTests: XCTestCase {
    func testEveryMessageSaysWhoHeIs() {
        let all = [ShareText.piece(.rug, goodDays: 21),
                   ShareText.streak(days: 7, habit: "Read"),
                   ShareText.month("December", goodDays: 18, pieces: [.rug, .lamp]),
                   ShareText.month("November", goodDays: 1, pieces: []),
                   ShareText.whoHeIs]
        for m in all {
            XCTAssertTrue(m.contains("Fox Buddy"), m)
            XCTAssertTrue(m.contains("Narmeset"), m)
            XCTAssertTrue(m.contains("habit"), m)
        }
    }

    func testWording() {
        XCTAssertTrue(ShareText.piece(.rug, goodDays: 21).hasSuffix("After 21 good days, his den just got its rug."))
        XCTAssertTrue(ShareText.streak(days: 7, habit: "Read").hasPrefix("7 days of read in a row."))
        XCTAssertTrue(ShareText.month("December", goodDays: 18, pieces: [.rug, .lamp]).contains("its rug and its reading lamp"))
        XCTAssertTrue(ShareText.month("November", goodDays: 1, pieces: []).contains("1 good day."))
        XCTAssertEqual(ShareText.list(["a", "b", "c"]), "a, b, and c")
    }
}
