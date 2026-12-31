import XCTest
@testable import Yoru

final class BlackBarsTests: XCTestCase {
    private func depths(vertical: [Float], horizontal: [Float] = Array(repeating: 0, count: 8)) -> [Float] {
        vertical + horizontal
    }

    private let letterbox: [Float] = Array(repeating: 0.128, count: 8)
    private let full: [Float] = Array(repeating: 0, count: 8)

    func testFirstSizeIsTakenAtOnce() {
        var bars = BlackBars()
        XCTAssertTrue(bars.update(depths(vertical: letterbox), at: 10))
        XCTAssertEqual(bars.vertical, 0.128)
        XCTAssertEqual(bars.horizontal, 0)
    }

    func testBlackPictureChangesNothing() {
        var bars = BlackBars()
        let black = Array(repeating: Float(-1), count: 16)
        XCTAssertFalse(bars.update(black, at: 0))
        XCTAssertTrue(bars.update(depths(vertical: letterbox), at: 1))
        for time in 2..<10 { XCTAssertFalse(bars.update(black, at: Double(time))) }
        XCTAssertEqual(bars.vertical, 0.128)
    }

    func testDarkLinesDoNotHideTheEdge() {
        var bars = BlackBars()
        _ = bars.update(depths(vertical: [0.3, -1, 0.128, 0.4, -1, 0.2, 0.129, 0.35]), at: 0)
        XCTAssertEqual(bars.vertical, 0.128)
    }

    func testAnotherSizeHasToStay() {
        var bars = BlackBars()
        _ = bars.update(depths(vertical: letterbox), at: 0)
        XCTAssertFalse(bars.update(depths(vertical: full), at: 1))
        XCTAssertFalse(bars.update(depths(vertical: full), at: 2.5))
        // Back in between, as after a subtitle: the time starts again.
        XCTAssertFalse(bars.update(depths(vertical: letterbox), at: 2.6))
        XCTAssertFalse(bars.update(depths(vertical: full), at: 3))
        XCTAssertFalse(bars.update(depths(vertical: full), at: 4.9))
        XCTAssertTrue(bars.update(depths(vertical: full), at: 5))
        XCTAssertEqual(bars.vertical, 0)
    }

    func testMovingDarknessIsNoBar() {
        var bars = BlackBars()
        _ = bars.update(depths(vertical: full), at: 0)
        for step in 1..<60 {
            let depth = 0.05 + Float(step % 7) * 0.02
            XCTAssertFalse(bars.update(depths(vertical: Array(repeating: depth, count: 8)), at: Double(step) / 10))
        }
        XCTAssertEqual(bars.vertical, 0)
    }
}
