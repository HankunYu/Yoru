import XCTest
@testable import Yoru

final class PinchDragTests: XCTestCase {
    func testSidewaysSeeksSoon() {
        XCTAssertEqual(PinchDrag(right: 0.02, up: 0), .scrub)
        XCTAssertEqual(PinchDrag(right: -0.03, up: 0.02), .scrub)
        XCTAssertNil(PinchDrag(right: 0.015, up: 0))
    }

    func testTippingTakesALongerAndStraighterWay() {
        XCTAssertNil(PinchDrag(right: 0, up: 0.05))
        XCTAssertEqual(PinchDrag(right: 0, up: 0.06), .tip)
        XCTAssertEqual(PinchDrag(right: 0.02, up: -0.07), .tip)
        XCTAssertNil(PinchDrag(right: 0.05, up: 0.08))
    }

    func testAStartUpOrDownStillBecomesASeek() {
        // Closing the fingers pulls the hand down before it goes sideways.
        XCTAssertNil(PinchDrag(right: 0.005, up: -0.03))
        XCTAssertEqual(PinchDrag(right: 0.04, up: -0.03), .scrub)
    }
}
