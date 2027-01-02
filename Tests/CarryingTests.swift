import simd
import XCTest
@testable import Yoru

final class CarryingTests: XCTestCase {
    func testWhatIsAtRestGetsNowhere() {
        var carrying = Carrying(least: 0.005)
        XCTAssertFalse(carrying.record([1, 1, 1]))
        for step in 0..<50 { XCTAssertFalse(carrying.record([1 + Float(step % 2) * 0.003, 1, 1])) }
    }

    /// Slowly carried is carried too: the steps add up.
    func testSmallStepsAddUp() {
        var carrying = Carrying(least: 0.005)
        let moves = (0..<50).filter { carrying.record([Float($0) * 0.001, 0, 0]) }
        XCTAssertGreaterThanOrEqual(moves.count, 8)
    }

    func testAfterAGapItStartsAnew() {
        var carrying = Carrying(least: 0.005)
        _ = carrying.record([0, 0, 0])
        XCTAssertFalse(carrying.record(nil))
        XCTAssertFalse(carrying.record([1, 0, 0]))
    }

    private func move(_ hand: inout PinchingHand, gap: Float, to x: Float) -> Bool {
        hand.record(thumb: [x, 0, 0], index: [x + gap, 0, 0])
    }

    func testOnlyAClosedHandCarries() {
        var hand = PinchingHand()
        XCTAssertFalse(move(&hand, gap: 0.06, to: 0))
        XCTAssertFalse(move(&hand, gap: 0.06, to: 0.3))
        XCTAssertFalse(move(&hand, gap: 0.012, to: 0.3))
        XCTAssertTrue(move(&hand, gap: 0.012, to: 0.35))
        // Not let go of by a little wavering, but by opening.
        XCTAssertTrue(move(&hand, gap: 0.028, to: 0.4))
        XCTAssertFalse(move(&hand, gap: 0.05, to: 0.5))
    }

    func testAHandAtRestCarriesNothing() {
        var hand = PinchingHand()
        for step in 0..<50 { XCTAssertFalse(move(&hand, gap: 0.012, to: Float(step % 3) * 0.003)) }
    }

    func testAHandOutOfSightCarriesNothing() {
        var hand = PinchingHand()
        _ = move(&hand, gap: 0.012, to: 0)
        XCTAssertFalse(hand.record(thumb: nil, index: [0.5, 0, 0]))
        XCTAssertFalse(move(&hand, gap: 0.012, to: 0.5))
    }
}
