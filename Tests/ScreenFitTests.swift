import XCTest
@testable import Yoru

final class ScreenFitTests: XCTestCase {
    private func screen(_ width: Float) -> ScreenFit { ScreenFit(grownTo: width, foot: -0.6) }

    func testTheUsualSizeIsThatOfAFixedScreen() {
        let usual = screen(ScreenFit.usualWidth), fixed = ScreenFit(distance: 5)
        XCTAssertEqual(usual.distance, fixed.distance)
        XCTAssertEqual(usual.width, fixed.width)
        for eyes in [Float(0.3), 1.2, 1.7] {
            XCTAssertEqual(screen(ScreenFit.usualWidth).lift(half: 1.8, eyes: eyes, tilt: 0), 0)
        }
    }

    func testGrowingGoesAwayAndLooksNoSmaller() {
        var last = screen(4)
        for width in stride(from: Float(4.5), through: ScreenFit.widths.upperBound, by: 0.5) {
            let next = screen(width)
            XCTAssertGreaterThanOrEqual(next.distance, last.distance)
            XCTAssertGreaterThan(next.width / next.distance, last.width / last.distance)
            last = next
        }
        XCTAssertEqual(last.distance, 22, accuracy: 0.001)
        XCTAssertEqual(screen(4).distance, 5)
    }

    func testAGrownScreenStandsOverTheGround() {
        for width in stride(from: Float(8), through: ScreenFit.widths.upperBound, by: 1) {
            let screen = screen(width), half = screen.height / 2
            for eyes in [Float(0.4), 1.2, 1.7] {
                // Low eyes have the ground make room for the usual size, and for no more.
                let usual = min(eyes - self.screen(ScreenFit.usualWidth).height / 2, -0.6)
                XCTAssertGreaterThanOrEqual(eyes + screen.lift(half: half, eyes: eyes, tilt: 0) - half, usual - 0.001)
            }
        }
    }

    func testTippedUpItFacesTheViewerAgainWithoutTurningBack() {
        let screen = screen(ScreenFit.widths.upperBound), half = screen.height / 2
        XCTAssertEqual(screen.lift(half: half, eyes: 1.2, tilt: .pi / 2), 0)
        var last: Float = 0
        for tilt in stride(from: Float(0), through: .pi / 2, by: 0.02) {
            let height = tilt + atan(screen.lift(half: half, eyes: 1.2, tilt: tilt) / screen.distance)
            XCTAssertGreaterThanOrEqual(height, last)
            last = height
        }
    }

    func testAPullStaysWithinTheLimitsAndFindsTheUsualSize() {
        XCTAssertEqual(ScreenFit.width(pulledTo: 100), 40)
        XCTAssertEqual(ScreenFit.width(pulledTo: 1), 4)
        XCTAssertEqual(ScreenFit.width(pulledTo: 6.7), ScreenFit.usualWidth)
        XCTAssertEqual(ScreenFit.width(pulledTo: 9), 9)
    }
}
