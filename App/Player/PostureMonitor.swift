import UIKit

/// How the device is being held, as far as video layout is concerned.
enum Posture: Equatable {
    /// Flat (or a device without a hinge).
    case flat
    /// Half-folded on the inner display; `fold` is the division region in the observed
    /// view's coordinates.
    case halfFolded(fold: CGRect)
    /// Folded shut; the app is on the outer display.
    case closed
}

/// Derives `Posture` from what a `DisplayRegionSource` reports for the observed view.
///
/// Call `invalidate()` from the observed view's layout pass so region changes are picked up.
@MainActor
final class PostureMonitor {
    private(set) var posture: Posture = .flat

    var onChange: ((Posture) -> Void)?

    private weak var view: UIView?
    private let source: any DisplayRegionSource

    init(view: UIView, source: any DisplayRegionSource) {
        self.view = view
        self.source = source
        source.onHingeChange = { [weak self] in self?.invalidate() }
    }

    func invalidate() {
        guard let view else { return }
        let newPosture = Self.posture(isClosed: source.isClosed, fold: source.fold(in: view))
        guard newPosture != posture else { return }
        posture = newPosture
        Log.player.info("Posture changed: \(String(describing: newPosture), privacy: .public)")
        onChange?(newPosture)
    }

    nonisolated static func posture(isClosed: Bool, fold: CGRect?) -> Posture {
        if isClosed {
            return .closed
        }
        if let fold {
            return .halfFolded(fold: fold)
        }
        return .flat
    }
}
