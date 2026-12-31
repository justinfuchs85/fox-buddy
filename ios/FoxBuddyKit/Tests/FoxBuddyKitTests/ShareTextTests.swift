import XCTest
@testable import FoxBuddyKit

final class ShareTextTests: XCTestCase {
    func testThePictureSaysWhoHeIs() {
        for word in ["Narmeset", "Fox Buddy", "habit"] { XCTAssertTrue(ShareText.whoHeIs.contains(word)) }
    }

    func testMessagesOnlySayWhatHappened() {
        XCTAssertEqual(ShareText.piece(.rug, goodDays: 21), "Narmeset's den just got its rug, after 21 good days.")
        XCTAssertEqual(ShareText.streak(days: 7, habit: "Exercise"), "7 days of exercise in a row.")
        XCTAssertEqual(ShareText.month("December", goodDays: 18, pieces: [.rug, .lamp]),
                       "December: 18 good days. Narmeset's den got its rug and its reading lamp out of it.")
        XCTAssertEqual(ShareText.month("November", goodDays: 1, pieces: []), "November: 1 good day.")
        XCTAssertEqual(ShareText.list(["a", "b", "c"]), "a, b, and c")
    }
}
