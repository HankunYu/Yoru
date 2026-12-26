import RealityKit
import SwiftUI

/// The immersive space: the picture on a screen ahead of the viewer, or around them.
///
/// Looking at the picture and pinching does what touching it does in the window, through
/// the same keys: a tap, a double tap by thirds, a drag sideways to scrub, a hold. A drag
/// up or down, which has nothing to do here otherwise, tips the picture.
struct PictureSpace: View {
    static let id = "picture"
    let coordinator: PlaybackCoordinator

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

    var body: some View {
        // Read here, so that a new picture runs the update.
        let material = coordinator.output.material
        let geometry = coordinator.output.geometry
        let projection = coordinator.presentation.projection
        RealityView { content in
            content.add(coordinator.stage.root)
        } update: { _ in
            coordinator.stage.show(material: material, geometry: geometry, projection: projection)
        }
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
        .onAppear { coordinator.spaceDidOpen() }
        .onDisappear { coordinator.spaceDidClose() }
    }

    private var tap: some Gesture {
        SpatialTapGesture().targetedToAnyEntity().onEnded { _ in coordinator.press(.tap) }
    }

    private var doubleTap: some Gesture {
        SpatialTapGesture(count: 2).targetedToAnyEntity().onEnded { value in
            let point = value.convert(value.location3D, from: .local, to: coordinator.stage.root)
            coordinator.press(.doubleTap(atFraction: coordinator.stage.fraction(at: point)))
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
                    value.inputDevicePose3D?.position ?? value.location3D, from: .local, to: coordinator.stage.root
                )
                if drag == nil {
                    // The axis is that of the first movement, for the whole gesture.
                    let travel = value.translation3D
                    let scrubs = abs(travel.x) >= abs(travel.y)
                    let stage = coordinator.stage
                    drag = Drag(
                        origin: hand, axis: scrubs ? stage.viewerRight : stage.viewerUp,
                        scrubs: scrubs, tilt: stage.tilt
                    )
                    if scrubs { coordinator.model?.handle(.began) }
                }
                guard let drag else { return }
                let meters = simd_dot(hand - drag.origin, drag.axis)
                if drag.scrubs {
                    coordinator.model?.handle(.moved(points: CGFloat(meters * Self.pointsPerMeter)))
                } else {
                    coordinator.stage.setTilt(drag.tilt + meters * Self.tiltPerMeter)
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

/// Keeps the scenes in step with the playback: the immersive space open while the picture
/// belongs there, and the window in the shape of what it shows.
struct WindowArrangement: ViewModifier {
    let coordinator: PlaybackCoordinator
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.scenePhase) private var scenePhase

    private struct SpaceRequest: Equatable {
        var isWanted: Bool
        var isActive: Bool
    }

    func body(content: Content) -> some View {
        content
            .background { WindowShape(shape: shape) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { coordinator.windowDidLeave() }
            }
            // Not run when the space opens or closes by itself: the system closing it is
            // not undone here, but when the app is active again.
            .task(id: SpaceRequest(isWanted: coordinator.place == .space, isActive: scenePhase == .active)) {
                if coordinator.place == .space {
                    guard scenePhase == .active, !coordinator.isSpaceOpen else { return }
                    if case .opened = await openImmersiveSpace(id: PictureSpace.id) { return }
                    coordinator.setPlace(.window)
                } else if coordinator.isSpaceOpen {
                    await dismissImmersiveSpace()
                }
            }
    }

    private var shape: WindowShape.Shape {
        guard coordinator.isActive else { return .free }
        if coordinator.place == .space { return .controls }
        return coordinator.output.geometry.map { .picture(aspect: CGFloat($0.eyeAspect)) } ?? .unchanged
    }
}

/// Asks the system for the window's size and how it may be resized.
private struct WindowShape: UIViewRepresentable {
    enum Shape: Equatable {
        /// The browser: any size, the one it had before something played.
        case free
        /// A picture: its proportions, kept while resizing.
        case picture(aspect: CGFloat)
        /// The controls alone, with the picture in the space.
        case controls
        /// Playing, with the picture not known yet.
        case unchanged
    }

    let shape: Shape

    final class Probe: UIView {
        // The bar, with a little air around it.
        private static let controlsSize = CGSize(width: PlayerBar.width + 40, height: 200)

        var shape = Shape.free
        private var applied = Shape.free
        private var freeSize: CGSize?
        // How tall the window last was around a picture.
        private var pictureHeight: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard shape != applied, shape != .unchanged, let window, let scene = window.windowScene else { return }
            let size = window.bounds.size
            // What the window is to return to: its size now says nothing of that while
            // it is the controls.
            var height = size.height
            switch applied {
            case .free: freeSize = size
            case .picture: pictureHeight = size.height
            case .controls: height = pictureHeight ?? freeSize?.height ?? 720
            case .unchanged: break
            }
            applied = shape
            let preferences: UIWindowScene.GeometryPreferences.Vision
            switch shape {
            case .free:
                preferences = .init(size: freeSize, resizingRestrictions: .freeform)
            case .picture(let aspect):
                // The height it has, unless that makes it wider than a window should be.
                let width = min(height * aspect, 1800)
                preferences = .init(size: CGSize(width: width, height: width / aspect), resizingRestrictions: .uniform)
            case .controls:
                preferences = .init(size: Self.controlsSize, resizingRestrictions: .uniform)
            case .unchanged:
                return
            }
            scene.requestGeometryUpdate(preferences)
        }
    }

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ view: Probe, context: Context) {
        view.shape = shape
        view.apply()
    }
}
