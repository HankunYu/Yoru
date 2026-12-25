import UIKit

/// What the display takes away from a view: the fold it bends along and the parts something
/// sits in front of (a camera housing). The one place that knows which system API answers that.
@MainActor
protocol DisplayRegionSource: AnyObject {
    /// Folded shut, with the app on the outer display.
    var isClosed: Bool { get }
    /// Called when the hinge moves; regions are to be read again.
    var onHingeChange: (() -> Void)? { get set }
    /// The active fold, in `view`'s coordinates.
    func fold(in view: UIView) -> CGRect?
    /// The active occlusions, in `view`'s coordinates.
    func occlusions(in view: UIView) -> [CGRect]
    /// Lines for the diagnostics overlay.
    func diagnostics(in view: UIView) -> [String]
}

enum DisplayRegions {
    /// The source for this system. `hingeView` receives the hinge interaction where there is one.
    @MainActor
    static func makeSource(hingeView: UIView) -> any DisplayRegionSource {
        if #available(iOS 27.1, *) {
            ReservedRegionSource(hingeView: hingeView)
        } else {
            SafeAreaRegionSource()
        }
    }
}

/// Reads the hinge and the view's reserved regions. The fold position is never assumed to
/// be the middle of the screen.
@available(iOS 27.1, *)
@MainActor
private final class ReservedRegionSource: DisplayRegionSource {
    var onHingeChange: (() -> Void)?
    private var hinge: UIHinge?

    init(hingeView: UIView) {
        let interaction = UIHingeInteraction { [weak self] _, update in
            self?.hinge = update.hinge
            self?.onHingeChange?()
        }
        hingeView.addInteraction(interaction)
    }

    var isClosed: Bool { hinge?.status == .closed }

    func fold(in view: UIView) -> CGRect? {
        view.reservedRegions(kind: .division).first(where: \.isActive)?.frame
    }

    func occlusions(in view: UIView) -> [CGRect] {
        view.reservedRegions(kind: .occlusion).filter(\.isActive).map(\.frame)
    }

    func diagnostics(in view: UIView) -> [String] {
        var lines: [String] = []
        if let hinge {
            lines.append(String(format: "hinge: status=%d %.1f°", hinge.status.rawValue, hinge.angle * 180 / .pi))
        }
        for region in view.reservedRegions(kind: .division, options: .includeInactive) {
            lines.append("division: \(region.frame.integral) active=\(region.isActive)")
        }
        for region in view.reservedRegions(kind: .occlusion, options: .includeInactive) {
            lines.append("occlusion: \(region.frame.integral) active=\(region.isActive)")
        }
        return lines
    }
}

/// For systems without reserved regions, which run on no folding device: there is no fold,
/// and the safe area's side insets stand in for the occlusions.
@MainActor
final class SafeAreaRegionSource: DisplayRegionSource {
    var onHingeChange: (() -> Void)?
    let isClosed = false

    func fold(in view: UIView) -> CGRect? { nil }

    func occlusions(in view: UIView) -> [CGRect] {
        Self.sideStrips(
            insets: view.safeAreaInsets, bounds: view.bounds,
            orientation: view.window?.windowScene?.interfaceOrientation ?? .unknown
        )
    }

    func diagnostics(in view: UIView) -> [String] {
        occlusions(in: view).map { "occlusion (safe area): \($0.integral)" }
    }

    /// The safe area says only how far to stay from an edge, not where along it the camera
    /// is, so an inset side becomes a strip down that whole side. A phone on its side is
    /// inset alike at both ends though the camera is at one, the end that is its top when
    /// upright: only that end counts. The top and bottom insets are left to the layout's
    /// own safe-area constraints.
    nonisolated static func sideStrips(
        insets: UIEdgeInsets, bounds: CGRect, orientation: UIInterfaceOrientation
    ) -> [CGRect] {
        var strips: [CGRect] = []
        // `landscapeRight` is the interface's name for the device's top being on the left.
        if insets.left > 0, orientation != .landscapeLeft {
            strips.append(CGRect(x: bounds.minX, y: bounds.minY, width: insets.left, height: bounds.height))
        }
        if insets.right > 0, orientation != .landscapeRight {
            strips.append(CGRect(x: bounds.maxX - insets.right, y: bounds.minY, width: insets.right, height: bounds.height))
        }
        return strips
    }
}
