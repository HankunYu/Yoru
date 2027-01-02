import RealityKit
import SwiftUI

/// The immersive space: the picture on a screen ahead of the viewer, or around them.
struct PictureSpace: View {
    static let id = "picture"
    let coordinator: PlaybackCoordinator
    // Names this view of the space: the last one may leave after this one has come.
    @State private var id = UUID()

    var body: some View {
        // Read here, so that a new picture runs the update.
        let material = coordinator.output.material
        let geometry = coordinator.output.geometry
        let projection = coordinator.presentation.projection
        let pose = coordinator.presentation.pose
        let screen = coordinator.surroundings.screen(grownTo: coordinator.screenWidth)
        let scenery = coordinator.scenery
        let roomLight = coordinator.seesRoom ? Float(coordinator.roomBrightness) : nil
        RealityView { content in
            content.add(coordinator.stage.root)
        } update: { _ in
            coordinator.stage.show(material: material, geometry: geometry, projection: projection, pose: pose,
                                   on: screen)
            coordinator.stage.dimRoom(to: roomLight)
            coordinator.sceneryStage.show(scenery, geometry: geometry)
        }
        .modifier(PictureGestures(coordinator: coordinator, surface: coordinator.stage))
        .onWorldRecenter { phase in coordinator.worldRecenter(phase) }
        .onAppear { coordinator.spaceDidOpen(id) }
        .onDisappear { coordinator.spaceDidClose(id) }
    }
}

/// Asks the system for the player window's size and how it may be resized: the shape of
/// the picture, or of the controls alone while the picture is in the space.
struct PlayerWindowShape: UIViewRepresentable {
    enum Shape: Equatable {
        /// A picture: its proportions, kept while resizing.
        case picture(aspect: CGFloat)
        /// The controls alone, with the picture in the space.
        case controls
        /// The picture is not known yet.
        case unchanged
    }

    /// The window with the picture in the space: as tall as the browser, whose place
    /// it takes, and empty but for the bar along its lower edge. The height is what
    /// puts the bar under the eyes' level, half of it below the middle the two windows
    /// share: at the middle the bar stood too high (the user), and a taller window
    /// brings it lower. The browser returns to the same middle.
    static let spaceSize = CGSize(width: PlayerBar.width + 40, height: 720)

    let shape: Shape

    final class Probe: UIView {

        var shape = Shape.unchanged
        private var applied = Shape.unchanged
        // How tall the window last was around a picture.
        private var pictureHeight: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard shape != applied, shape != .unchanged, let window, let scene = window.windowScene else { return }
            // What the window is to return to: its size now says nothing of that while
            // it is the controls.
            var height = window.bounds.height
            switch applied {
            case .picture: pictureHeight = height
            case .controls: height = pictureHeight ?? height
            case .unchanged: break
            }
            applied = shape
            let preferences: UIWindowScene.GeometryPreferences.Vision
            switch shape {
            case .picture(let aspect):
                // The height it has, unless that makes it wider than a window should be.
                let width = min(max(height, 400) * aspect, 1800)
                preferences = .init(size: CGSize(width: width, height: width / aspect), resizingRestrictions: .uniform)
            case .controls:
                // Spelled out: a bare `.none` would be the optional's, which asks for nothing.
                preferences = .init(
                    size: PlayerWindowShape.spaceSize, resizingRestrictions: UIWindowScene.ResizingRestrictions.none
                )
            case .unchanged:
                return
            }
            scene.requestGeometryUpdate(preferences) { error in
                Log.player.error("The window's size was not taken: \(error, privacy: .public)")
            }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        // Only there to reach the window: a pinch meant for the picture behind an
        // empty window goes through.
        probe.isUserInteractionEnabled = false
        return probe
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.shape = shape
        view.apply()
    }
}
