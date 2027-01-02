import CoreGraphics
import Testing
@testable import Yoru

struct SurroundZonesTests {
    private let phone = CGRect(x: 0, y: 0, width: 874, height: 402)
    private var zones: SurroundZones { SurroundZones(picture: phone, in: phone) }

    @Test func theEdgesAreAsWideAsAThumb() {
        #expect(zones.area == CGRect(x: 0, y: 28, width: 874, height: 346))
        #expect(zones.middle == CGRect(x: 80, y: 72, width: 714, height: 258))
        let upright = CGRect(x: 0, y: 0, width: 402, height: 874)
        #expect(abs(SurroundZones(picture: upright, in: upright).middle.minX - 48.24) < 0.01)
    }

    /// Half-folded the picture ends at the fold, where the system takes no drags.
    @Test func theFoldIsNoEdgeOfTheDisplay() {
        let display = CGRect(x: 0, y: 0, width: 740, height: 760)
        let zones = SurroundZones(picture: CGRect(x: 0, y: 0, width: 740, height: 370), in: display)
        #expect(zones.area == CGRect(x: 0, y: 28, width: 740, height: 342))
    }

    @Test func theMiddleTurnsTheViewEitherWay() {
        let middle = CGPoint(x: 437, y: 201)
        #expect(zones.action(from: middle, isHorizontal: true) == .turn)
        #expect(zones.action(from: middle, isHorizontal: false) == .turn)
    }

    @Test func anEdgeDoesItsOneThingAndElseTurnsTheView() {
        let left = CGPoint(x: 40, y: 201), right = CGPoint(x: 840, y: 201)
        #expect(zones.action(from: left, isHorizontal: false) == .slide(isLeftHalf: true))
        #expect(zones.action(from: right, isHorizontal: false) == .slide(isLeftHalf: false))
        #expect(zones.action(from: left, isHorizontal: true) == .turn)
        #expect(zones.action(from: right, isHorizontal: true) == .turn)
        for y in [50.0, 350.0] {
            #expect(zones.action(from: CGPoint(x: 437, y: y), isHorizontal: true) == .scrub)
            #expect(zones.action(from: CGPoint(x: 437, y: y), isHorizontal: false) == .turn)
        }
    }

    @Test func aCornerHasBoth() {
        let corner = CGPoint(x: 840, y: 350)
        #expect(zones.action(from: corner, isHorizontal: true) == .scrub)
        #expect(zones.action(from: corner, isHorizontal: false) == .slide(isLeftHalf: false))
    }
}
