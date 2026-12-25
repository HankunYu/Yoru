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
        var shape = Shape.free
        private var applied = Shape.free
        private var freeSize: CGSize?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard shape != applied, shape != .unchanged, let window, let scene = window.windowScene else { return }
            let size = window.bounds.size
            if applied == .free { freeSize = size }
            applied = shape
            let preferences: UIWindowScene.GeometryPreferences.Vision
            switch shape {
            case .free:
                preferences = .init(size: freeSize, resizingRestrictions: .freeform)
            case .picture(let aspect):
                // The height it has, unless that makes it wider than a window should be.
                let width = min(size.height * aspect, 1800)
                preferences = .init(size: CGSize(width: width, height: width / aspect), resizingRestrictions: .uniform)
            case .controls:
                preferences = .init(size: CGSize(width: 820, height: 300), resizingRestrictions: .uniform)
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
