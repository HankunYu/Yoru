import RealityKit
import SwiftUI

/// The immersive space: the picture on a screen ahead of the viewer, or around them.
struct PictureSpace: View {
    static let id = "picture"
    let coordinator: PlaybackCoordinator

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
        .modifier(PictureGestures(coordinator: coordinator, surface: coordinator.stage))
        .onAppear { coordinator.spaceDidOpen() }
        .onDisappear { coordinator.spaceDidClose() }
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
                // Spelled out: a bare `.none` would be the optional's, which asks for nothing.
                preferences = .init(
                    size: Self.controlsSize, resizingRestrictions: UIWindowScene.ResizingRestrictions.none
                )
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
