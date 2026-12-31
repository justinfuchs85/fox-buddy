import XCTest
@testable import FoxBuddyKit

final class DenTintTests: XCTestCase {
    func testFourDarkColours() {
        XCTAssertEqual(DenTint.allCases.map(\.rawValue), ["navy", "pine", "rose", "rust"])
        for t in DenTint.allCases {
            let p = t.palette
            // dark enough for cream ink: every room colour is well under a quarter brightness
            for c in [p.surface, p.raised, p.sunk] {
                let lum = (Double((c >> 16) & 0xFF) * 0.3 + Double((c >> 8) & 0xFF) * 0.59 + Double(c & 0xFF) * 0.11) / 255
                XCTAssertLessThan(lum, 0.25, t.name)
            }
            XCTAssertNotEqual(p.surface, p.sunk)
        }
        XCTAssertEqual(DenTint.navy.wallpaper, "den-wallpaper")
        XCTAssertEqual(DenTint.rose.wallpaper, "den-wallpaper-rose")
    }

    func testTheWatchGetsTheColour() {
        let l = Ledger(started: Day(Date()))
        XCTAssertEqual(WatchDen.from(l).tint, DenTint.current.rawValue)
        // an older den, without a colour, still opens
        var d = WatchDen.from(l); d.tint = nil
        XCTAssertNil(WatchDen.decode(d.encoded()!)!.tint)
    }
}
