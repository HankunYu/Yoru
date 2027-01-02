import UIKit

/// Translates touches on the video into mpv `GESTURE_*` key presses.
/// `Key` also names the keys of gestures recognized elsewhere (the visionOS space).
///
/// What each gesture does is decided by mpv's input bindings (`TouchBindings`, overridable
/// in the user's input.conf), not here. Vertical drags and pinches are
/// quantized into repeated presses, the same way a mouse wheel produces ticks.
///
/// The horizontal drag is the exception: seeking has to follow the finger continuously,
/// which discrete key presses cannot express, so it is reported through `Scrub` instead.
@MainActor
final class TouchInput: NSObject, UIGestureRecognizerDelegate {
    enum Key: String {
        case tap = "GESTURE_TAP"
        case doubleTapLeft = "GESTURE_DOUBLE_TAP_LEFT"
        case doubleTapCenter = "GESTURE_DOUBLE_TAP_CENTER"
        case doubleTapRight = "GESTURE_DOUBLE_TAP_RIGHT"
        case leftUp = "GESTURE_LEFT_UP"
        case leftDown = "GESTURE_LEFT_DOWN"
        case rightUp = "GESTURE_RIGHT_UP"
        case rightDown = "GESTURE_RIGHT_DOWN"
        case pinchIn = "GESTURE_PINCH_IN"
        case pinchOut = "GESTURE_PINCH_OUT"
        case hold = "GESTURE_HOLD"
        case fist = "GESTURE_FIST"
        case openPalm = "GESTURE_OPEN_PALM"

        /// The key of a double tap at `fraction` of the way across the picture
        /// (0 leading, 1 trailing): that of the third it falls in.
        static func doubleTap(atFraction fraction: CGFloat) -> Key {
            switch fraction {
            case ..<(1.0 / 3): .doubleTapLeft
            case (2.0 / 3)...: .doubleTapRight
            default: .doubleTapCenter
            }
        }
    }

    /// A horizontal drag, reported as the total travel in points since it began.
    enum Scrub {
        case began
        case moved(points: CGFloat)
        case ended
    }

    /// What a drag and a pinch do where the picture is one to look around in: they
    /// turn and widen the view, and are not keys. A drag along an edge still does what it
    /// does on a flat picture; see `SurroundZones`.
    struct ViewControl {
        /// Points moved since the last call.
        var drag: (CGPoint) -> Void
        /// The pinch's scale since it began; `hasBegun` with the first of a pinch.
        var pinch: (_ scale: CGFloat, _ hasBegun: Bool) -> Void
    }

    // Points of travel per emitted press.
    private static let slideStep: CGFloat = 9
    // Relative scale change per emitted press.
    private static let pinchStep: CGFloat = 0.04

    private let send: (Key) -> Void
    private let scrub: (Scrub) -> Void
    private let holdEnded: () -> Void
    private var scrubTravel: CGFloat = 0
    private weak var view: UIView?
    /// The part of the view showing the picture, in its coordinates; nil for all of it.
    /// Touches that start elsewhere (the controls' half of a half-folded display) are
    /// ignored; that area reports its own vertical drags through `verticalDrag`.
    var pictureRegion: CGRect?
    /// Set while a drag and a pinch on the picture move the view of it.
    var viewControl: ViewControl?
    /// A finger came down on the picture.
    var onTouch: (() -> Void)?
    /// What the drag under way does, settled as it begins.
    private var panAction: SurroundZones.Action?
    // Where its finger came down: once the drag is recognized it has moved on.
    private var panStart = CGPoint.zero
    private var panResidual: CGFloat = 0
    private var pinchReference: CGFloat = 1

    /// - Parameter holdEnded: Called when the finger lifts after a long press. mpv bindings
    ///   only fire on key down, so the end of a hold is reported separately.
    init(
        view: UIView,
        send: @escaping (Key) -> Void,
        scrub: @escaping (Scrub) -> Void,
        holdEnded: @escaping () -> Void
    ) {
        self.view = view
        self.send = send
        self.scrub = scrub
        self.holdEnded = holdEnded
        super.init()

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.require(toFail: doubleTap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan))
        pan.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch))
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold))
        hold.minimumPressDuration = 0.35

        for recognizer in [doubleTap, tap, pan, pinch, hold] {
            recognizer.delegate = self
            view.addGestureRecognizer(recognizer)
        }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let location = touch.location(in: recognizer.view)
        guard pictureRegion?.contains(location) ?? true else { return false }
        if recognizer is UIPanGestureRecognizer, recognizer.numberOfTouches == 0 {
            panStart = location
            onTouch?()
        }
        return true
    }

    /// Where drags on a picture to look around in do what.
    var surroundZones: SurroundZones? {
        view.map { SurroundZones(picture: pictureRegion ?? $0.bounds, in: $0.bounds) }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let view, recognizer is UIPanGestureRecognizer else { return true }
        return panStart.y > SurroundZones.systemInset && panStart.y < view.bounds.height - SurroundZones.systemInset
    }

    @objc private func handleTap() {
        send(.tap)
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        guard let view, view.bounds.width > 0 else { return }
        doubleTap(atFraction: recognizer.location(in: view).x / view.bounds.width)
    }

    /// A double tap at `fraction` of the way across (0 leading, 1 trailing), sent as the
    /// key of the third it falls in. Also used for double taps recognized outside this
    /// object's own view.
    func doubleTap(atFraction fraction: CGFloat) {
        send(.doubleTap(atFraction: fraction))
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let view else { return }
        switch recognizer.state {
        case .began:
            // Locked for the whole gesture by its start and its initial direction.
            let velocity = recognizer.velocity(in: view)
            let isHorizontal = abs(velocity.x) >= abs(velocity.y)
            if viewControl != nil, let surroundZones {
                panAction = surroundZones.action(from: panStart, isHorizontal: isHorizontal)
            } else {
                panAction = isHorizontal ? .scrub : .slide(isLeftHalf: panStart.x < view.bounds.midX)
            }
            panResidual = 0
            scrubTravel = 0
            recognizer.setTranslation(.zero, in: view)
            if panAction == .scrub {
                scrub(.began)
            }
        case .changed:
            guard let panAction else { return }
            let translation = recognizer.translation(in: view)
            recognizer.setTranslation(.zero, in: view)
            switch panAction {
            case .turn:
                viewControl?.drag(translation)
            case .scrub:
                scrubTravel += translation.x
                scrub(.moved(points: scrubTravel))
            case .slide(let isLeftHalf):
                // Dragging up is negative y.
                emitSteps(
                    -translation.y, step: Self.slideStep,
                    positive: isLeftHalf ? .leftUp : .rightUp,
                    negative: isLeftHalf ? .leftDown : .rightDown
                )
            }
        default:
            if panAction == .scrub {
                scrub(.ended)
            }
            panAction = nil
        }
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            send(.hold)
        case .ended, .cancelled, .failed:
            holdEnded()
        default:
            break
        }
    }

    @objc private func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
        if let viewControl {
            if recognizer.state == .began || recognizer.state == .changed {
                viewControl.pinch(recognizer.scale, recognizer.state == .began)
            }
            return
        }
        switch recognizer.state {
        case .began:
            pinchReference = 1
        case .changed:
            while recognizer.scale >= pinchReference * (1 + Self.pinchStep) {
                pinchReference *= 1 + Self.pinchStep
                send(.pinchOut)
            }
            while recognizer.scale <= pinchReference * (1 - Self.pinchStep) {
                pinchReference *= 1 - Self.pinchStep
                send(.pinchIn)
            }
        default:
            break
        }
    }

    /// A vertical drag recognized outside this object's own view (the split control panel),
    /// fed through the same brightness / volume bindings as one on the picture.
    /// - Parameter travel: Points moved since the last call, positive upwards; nil when
    ///   the drag begins.
    func verticalDrag(isLeftHalf: Bool, travel: CGFloat?) {
        guard let travel else {
            panResidual = 0
            return
        }
        emitSteps(
            travel, step: Self.slideStep,
            positive: isLeftHalf ? .leftUp : .rightUp,
            negative: isLeftHalf ? .leftDown : .rightDown
        )
    }

    /// A long press recognized outside this object's own view began or was released; it
    /// goes through the same binding as one on the picture.
    func hold(_ isHolding: Bool) {
        if isHolding {
            send(.hold)
        } else {
            holdEnded()
        }
    }

    private func emitSteps(_ delta: CGFloat, step: CGFloat, positive: Key, negative: Key) {
        panResidual += delta
        while panResidual >= step {
            panResidual -= step
            send(positive)
        }
        while panResidual <= -step {
            panResidual += step
            send(negative)
        }
    }
}
