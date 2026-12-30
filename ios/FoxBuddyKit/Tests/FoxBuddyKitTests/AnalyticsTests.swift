import XCTest
@testable import FoxBuddyKit

final class AnalyticsTests: XCTestCase {
    func fresh() -> (Analytics, UserDefaults) {
        let name = "analytics-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        return (Analytics(store: d), d)
    }

    func testOnByDefaultAndQueues() {
        let (a, _) = fresh()
        XCTAssertTrue(a.enabled)
        a.log("habit_logged", ["where": "den", "habit": "water"])
        XCTAssertEqual(a.queue.count, 1)
        XCTAssertEqual(a.queue[0].params["habit"], "water")
        #if DEBUG
        XCTAssertEqual(a.queue[0].params["debug_mode"], "1")
        #endif
    }

    func testOnlyKnownEventsAndPlainParams() {
        let (a, _) = fresh()
        a.log("my_secret_event")
        XCTAssertTrue(a.queue.isEmpty)
        a.log("setting", ["Bad Key": "x", "name": String(repeating: "a", count: 100)])
        XCTAssertNil(a.queue[0].params["Bad Key"])
        XCTAssertEqual(a.queue[0].params["name"]?.count, 40)
    }

    func testHabitNamesNeverLeave() {
        XCTAssertEqual(Analytics.habitKind("water"), "water")
        XCTAssertEqual(Analytics.habitKind("custom-1735000000"), "custom")
        XCTAssertEqual(Analytics.habitKind("Practice guitar"), "custom")
    }

    func testOffForgetsEverything() {
        let (a, d) = fresh()
        let id = a.installID
        a.log("app_open")
        a.enabled = false
        XCTAssertTrue(a.queue.isEmpty)
        XCTAssertNil(d.string(forKey: "analyticsID"))
        a.log("app_open")
        XCTAssertTrue(a.queue.isEmpty)                         // off: nothing queued
        a.enabled = true
        XCTAssertNotEqual(a.installID, id)                     // back on: a new random ID
    }

    func testVisitLength() {
        let (a, _) = fresh()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        a.began(at: t)
        a.log("screen", ["screen_name": "den"], at: t)
        a.opened(from: "widget", at: t)
        a.closed(at: t.addingTimeInterval(42))
        let close = a.queue.last!
        XCTAssertEqual(close.name, "app_close")
        XCTAssertEqual(close.params["engagement_time_msec"], "42000")
        XCTAssertEqual(close.params["session_id"], "1800000000")
        XCTAssertEqual(a.queue.first?.params["session_id"], "1800000000")      // a screen before the source is known
        XCTAssertEqual(a.queue[1].params["source"], "widget")
        a.sendSoon = false
    }

    func testQueueIsCapped() {
        let (a, _) = fresh()
        for _ in 0..<(Analytics.maxQueue + 20) { a.log("fox_tapped") }
        XCTAssertEqual(a.queue.count, Analytics.maxQueue)
    }
}
