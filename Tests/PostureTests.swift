import Testing
import UIKit
@testable import Yoru

@MainActor
private final class FakeRegionSource: DisplayRegionSource {
    var isClosed = false
    var onHingeChange: (() -> Void)?
    var fold: CGRect?

    func fold(in view: UIView) -> CGRect? { fold }
    func occlusions(in view: UIView) -> [CGRect] { [] }
    func diagnostics(in view: UIView) -> [String] { [] }
}

struct PostureTests {
    private let fold = CGRect(x: 0, y: 400, width: 600, height: 20)

    @Test func closedWinsOverAFold() {
        #expect(PostureMonitor.posture(isClosed: true, fold: fold) == .closed)
    }

    @Test func aFoldMeansHalfFolded() {
        #expect(PostureMonitor.posture(isClosed: false, fold: fold) == .halfFolded(fold: fold))
    }

    @Test func nothingReportedIsFlat() {
        #expect(PostureMonitor.posture(isClosed: false, fold: nil) == .flat)
    }

    @MainActor
    @Test func hingeChangesAreReadAgainAndReportedOnce() {
        let view = UIView()
        let source = FakeRegionSource()
        let monitor = PostureMonitor(view: view, source: source)
        var changes: [Posture] = []
        monitor.onChange = { changes.append($0) }

        source.fold = fold
        source.onHingeChange?()
        monitor.invalidate()
        source.isClosed = true
        source.onHingeChange?()

        #expect(changes == [.halfFolded(fold: fold), .closed])
    }

    private let sideways = CGRect(x: 0, y: 0, width: 874, height: 402)
    private let sidewaysInsets = UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)

    @Test func onlyTheCameraEndOfAPhoneOnItsSideIsOccluded() {
        let left = SafeAreaRegionSource.sideStrips(insets: sidewaysInsets, bounds: sideways, orientation: .landscapeRight)
        #expect(left == [CGRect(x: 0, y: 0, width: 62, height: 402)])
        let right = SafeAreaRegionSource.sideStrips(insets: sidewaysInsets, bounds: sideways, orientation: .landscapeLeft)
        #expect(right == [CGRect(x: 812, y: 0, width: 62, height: 402)])
    }

    @Test func bothInsetSidesCountWhenTheOrientationIsUnknown() {
        let strips = SafeAreaRegionSource.sideStrips(insets: sidewaysInsets, bounds: sideways, orientation: .unknown)
        #expect(strips.count == 2)
    }

    @Test func noSideInsetsMeanNoOcclusions() {
        let strips = SafeAreaRegionSource.sideStrips(
            insets: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0),
            bounds: CGRect(x: 0, y: 0, width: 402, height: 874), orientation: .portrait
        )
        #expect(strips.isEmpty)
    }
}
