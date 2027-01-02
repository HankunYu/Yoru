import RealityKit
import SwiftUI

/// What shows the picture as entities, in the window or in the space, as far as the
/// gestures on it need to know.
@MainActor
protocol PictureSurface: AnyObject {
    /// The entity whose coordinates the rest is given in.
    var root: Entity { get }
    /// How far across the picture a point lies, 0 at its leading edge and 1 at its
    /// trailing one.
    func fraction(at point: SIMD3<Float>) -> CGFloat
    /// The directions that are right and up for the viewer.
    var viewerRight: SIMD3<Float> { get }
    var viewerUp: SIMD3<Float> { get }
    /// How far the picture is tipped up from level, in radians; nil where it cannot be.
    var tilt: Float? { get }
    func setTilt(_ angle: Float)
}

/// Looking at the picture and pinching does what touching it does on iOS, through the
/// same keys: a tap, a double tap by thirds, a drag sideways to scrub, a hold. A drag up
/// or down, which has nothing to do here otherwise, tips a picture that can be tipped;
/// `PinchDrag` tells them apart. Both hands pull it larger or smaller where it has room.
///
/// The picture's entities take these themselves, with a collision shape and an input
/// target: the window and the space go one way.
struct PictureGestures: ViewModifier {
    let coordinator: PlaybackCoordinator
    let surface: any PictureSurface

    private struct Drag {
        /// Where the pinch began, and then where it became clear what it does: the travel
        /// counts from there, so that nothing jumps.
        var origin: SIMD3<Float>
        /// The viewer's directions as the pinch began.
        let right, up: SIMD3<Float>
        /// What it does, once that is clear, until the fingers part.
        var kind: PinchDrag?
        /// The tilt it tips the picture from.
        var tilt: Float = 0
    }

    // How far a meter of the hand's travel tips the picture, in radians: a forearm's
    // sweep takes it from level to well overhead.
    private static let tiltPerMeter: Float = 3

    // Points of a touch drag that a meter of the hand's travel stands for: a sweep of
    // the forearm goes about as far as a finger across a tablet.
    private static let pointsPerMeter: Float = 2000

    @State private var drag: Drag?
    // Both fall back by themselves when a gesture ends or the system takes it away.
    @GestureState private var isDragging = false
    @GestureState private var isHolding = false
    @GestureState private var isResizing = false
    // How wide the screen was as both hands took it.
    @State private var widthBefore: Float?
    // Both hands have had it since this one began to move, which so does nothing else.
    @State private var isSpent = false

    func body(content: Content) -> some View {
        content
            .gesture(doubleTap.exclusively(before: tap))
            .simultaneousGesture(scrub)
            .simultaneousGesture(hold)
            .simultaneousGesture(resize)
            .onChange(of: isDragging) { _, isDragging in
                guard !isDragging else { return }
                endDrag()
                if !isResizing { isSpent = false }
            }
            .onChange(of: isResizing) { _, isResizing in
                guard !isResizing else { return }
                widthBefore = nil
                // The hands do not part at once: what the later one still does is not meant.
                if !isDragging { isSpent = false }
            }
            .onChange(of: isHolding) { _, isHolding in
                if isHolding {
                    if !isSpent { coordinator.press(.hold) }
                } else {
                    coordinator.model?.endHoldSpeed()
                }
            }
    }

    private func endDrag() {
        if drag?.kind == .scrub { coordinator.model?.handle(.ended) }
        drag = nil
    }

    private var tap: some Gesture {
        SpatialTapGesture().targetedToAnyEntity().onEnded { _ in coordinator.press(.tap) }
    }

    private var doubleTap: some Gesture {
        SpatialTapGesture(count: 2).targetedToAnyEntity().onEnded { value in
            let point = value.convert(value.location3D, from: .local, to: surface.root)
            coordinator.press(.doubleTap(atFraction: surface.fraction(at: point)))
        }
    }

    /// A pinch moved sideways scrubs, one moved up or down tips the picture; both by how
    /// far the hand itself travels: what it would cover on the picture depends on how
    /// far away that is.
    private var scrub: some Gesture {
        DragGesture(minimumDistance: 20).targetedToAnyEntity()
            .updating($isDragging) { _, isDragging, _ in isDragging = true }
            .onChanged { value in
                guard !isHolding, !isSpent else { return }
                // Where the hand began and is; without a hand, where the pinch did and does.
                var (start, now) = (value.startLocation3D, value.location3D)
                if let first = value.startInputDevicePose3D, let pose = value.inputDevicePose3D {
                    (start, now) = (first.position, pose.position)
                }
                let hand = value.convert(now, from: .local, to: surface.root)
                var drag = drag ?? Drag(
                    origin: value.convert(start, from: .local, to: surface.root),
                    right: surface.viewerRight, up: surface.viewerUp
                )
                defer { self.drag = drag }
                let travel = hand - drag.origin
                let right = simd_dot(travel, drag.right), up = simd_dot(travel, drag.up)
                switch drag.kind {
                case .scrub:
                    coordinator.model?.handle(.moved(points: CGFloat(right * Self.pointsPerMeter)))
                case .tip:
                    surface.setTilt(drag.tilt + up * Self.tiltPerMeter)
                case nil:
                    guard let kind = PinchDrag(right: right, up: up) else { return }
                    drag.kind = kind
                    drag.origin = hand
                    drag.tilt = surface.tilt ?? 0
                    if kind == .scrub { coordinator.model?.handle(.began) }
                }
            }
    }

    /// Both hands pinching the picture and moved apart or together. Whatever one of them has
    /// begun alone is over.
    private var resize: some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.03).targetedToAnyEntity()
            .updating($isResizing) { _, isResizing, _ in isResizing = true }
            .onChanged { value in
                guard coordinator.canResizeScreen else { return }
                if widthBefore == nil {
                    widthBefore = coordinator.screenWidth
                    isSpent = true
                    endDrag()
                    coordinator.model?.endHoldSpeed()
                }
                coordinator.resizeScreen(to: (widthBefore ?? coordinator.screenWidth) * Float(value.magnification))
            }
    }

    private var hold: some Gesture {
        LongPressGesture(minimumDuration: 0.35).targetedToAnyEntity()
            .sequenced(before: DragGesture(minimumDistance: 0).targetedToAnyEntity())
            .updating($isHolding) { value, isHolding, _ in
                if case .second = value { isHolding = true }
            }
    }
}
