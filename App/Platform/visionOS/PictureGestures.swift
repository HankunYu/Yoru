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
/// or down, which has nothing to do here otherwise, tips a picture that can be tipped.
///
/// The picture's entities take these themselves, with a collision shape and an input
/// target: the window and the space go one way.
struct PictureGestures: ViewModifier {
    let coordinator: PlaybackCoordinator
    let surface: any PictureSurface

    private struct Drag {
        var origin: SIMD3<Float>
        /// The direction the hand's travel is measured along.
        var axis: SIMD3<Float>
        /// Sideways scrubs; up and down tips the picture, from this tilt.
        var scrubs: Bool
        var tilt: Float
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

    func body(content: Content) -> some View {
        content
            .gesture(doubleTap.exclusively(before: tap))
            .simultaneousGesture(scrub)
            .simultaneousGesture(hold)
            .onChange(of: isDragging) { _, isDragging in
                guard !isDragging, let drag else { return }
                if drag.scrubs { coordinator.model?.handle(.ended) }
                self.drag = nil
            }
            .onChange(of: isHolding) { _, isHolding in
                if isHolding {
                    coordinator.press(.hold)
                } else {
                    coordinator.model?.endHoldSpeed()
                }
            }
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
                guard !isHolding else { return }
                let hand = value.convert(
                    value.inputDevicePose3D?.position ?? value.location3D, from: .local, to: surface.root
                )
                if drag == nil {
                    // The axis is that of the first movement, for the whole gesture.
                    let travel = value.translation3D
                    let scrubs = abs(travel.x) >= abs(travel.y)
                    drag = Drag(
                        origin: hand, axis: scrubs ? surface.viewerRight : surface.viewerUp,
                        scrubs: scrubs, tilt: surface.tilt ?? 0
                    )
                    if scrubs { coordinator.model?.handle(.began) }
                }
                guard let drag else { return }
                let meters = simd_dot(hand - drag.origin, drag.axis)
                if drag.scrubs {
                    coordinator.model?.handle(.moved(points: CGFloat(meters * Self.pointsPerMeter)))
                } else if surface.tilt != nil {
                    surface.setTilt(drag.tilt + meters * Self.tiltPerMeter)
                }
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
