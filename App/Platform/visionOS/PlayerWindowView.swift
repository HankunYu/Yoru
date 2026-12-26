import RealityKit
import SwiftUI

/// The app's window while something plays: the picture, with the controls on a bar under
/// it that comes and goes with a tap; or, with the picture in the immersive space, the
/// bar alone.
struct PlayerWindowView: View {
    let coordinator: PlaybackCoordinator
    @State private var screen = WindowScreen()

    var body: some View {
        let model = coordinator.model
        let isInWindow = coordinator.place == .window
        ZStack {
            if isInWindow {
                WindowPicture(output: coordinator.output, screen: screen)
                    .modifier(PictureGestures(coordinator: coordinator, surface: screen))
                if let model {
                    PictureMessages(model: model)
                }
            } else if let model {
                SpaceControls(model: model, coordinator: coordinator)
            }
        }
        // Under the window and clear of it: nothing lies over the picture. While nothing
        // is done with it the bar leaves a handle behind, as in the space: there is
        // always something to look at that brings it back.
        .ornament(
            visibility: isInWindow && model != nil ? .visible : .hidden,
            attachmentAnchor: .scene(.bottom), contentAlignment: .top
        ) {
            if let model {
                let isExpanded = model.controlsVisible
                ZStack(alignment: .top) {
                    if isExpanded {
                        PlayerBar(model: model, coordinator: coordinator)
                            .transition(.opacity)
                    } else {
                        PlayerBarHandle(model: model)
                            .transition(.opacity)
                    }
                }
                .padding(.top, 24)
                .animation(.easeInOut(duration: 0.25), value: isExpanded)
            }
        }
        .ornament(
            visibility: model?.showsAdjustments == true ? .visible : .hidden,
            attachmentAnchor: .scene(.trailing), contentAlignment: .leading
        ) {
            if let model {
                // Beside the window it has no picture behind it, so it gets the system's glass.
                SidePanel(model: model)
                    .frame(width: 380, height: 560)
                    .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(.leading, 20)
            }
        }
        // With the picture away there is nowhere else for them.
        .ornament(
            visibility: !isInWindow && model?.showsDiagnostics == true ? .visible : .hidden,
            attachmentAnchor: .scene(.top), contentAlignment: .bottom
        ) {
            if let model {
                PlayerDiagnostics(model: model, environmentLines: { [] })
                    .frame(width: PlayerBar.width)
                    .padding(.bottom, 20)
            }
        }
    }
}

/// What is said over the picture in the window: waiting, the passing messages, a notice.
private struct PictureMessages: View {
    let model: PlayerModel

    var body: some View {
        ZStack {
            PlayerBackdrop(model: model, environmentLines: { [] }, darkensBehindControls: false)
                .allowsHitTesting(false)
            PlayerNoticeCard(model: model)
        }
        // In front of the picture, which lies in the window's plane.
        .offset(z: 12)
    }
}

/// The window with the picture in the space: the bar, or while nothing is done with it
/// only a handle to bring it back. The window keeps its size, so nothing jumps.
private struct SpaceControls: View {
    let model: PlayerModel
    let coordinator: PlaybackCoordinator

    var body: some View {
        // A notice has to be read, and may offer a way out.
        let isExpanded = model.controlsVisible || model.notice != nil
        ZStack(alignment: .bottom) {
            if isExpanded {
                PlayerBar(model: model, coordinator: coordinator, showsStatus: true)
                    .transition(.opacity)
            } else {
                PlayerBarHandle(model: model)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.easeInOut(duration: 0.25), value: isExpanded)
    }
}

/// The flat screen the window shows the picture on, in the window's plane.
@MainActor
final class WindowScreen: PictureSurface {
    let root = Entity()
    private let screen = ModelEntity()

    init() {
        // Takes the look-and-pinch gestures; the shape is scaled with the picture.
        screen.components.set(InputTargetComponent())
        screen.components.set(CollisionComponent(shapes: [.generateBox(width: 1, height: 1, depth: 0.001)]))
        root.addChild(screen)
    }

    /// Shows the picture `size` meters wide and high, or nothing without a model.
    func show(_ model: ModelComponent?, size: SIMD2<Float> = .zero) {
        screen.model = model
        screen.isEnabled = model != nil
        screen.scale = [max(size.x, 0.001), max(size.y, 0.001), 1]
    }

    func fraction(at point: SIMD3<Float>) -> CGFloat {
        CGFloat(screen.convert(position: point, from: root).x + 0.5)
    }

    // The window faces the viewer.
    var viewerRight: SIMD3<Float> { [1, 0, 0] }
    var viewerUp: SIMD3<Float> { [0, 1, 0] }
    var tilt: Float? { nil }
    func setTilt(_ angle: Float) {}
}

/// The picture on a flat screen in the window's plane, as large as fits.
private struct WindowPicture: View {
    let output: TextureOutput
    let screen: WindowScreen

    var body: some View {
        // Read here, so that a new picture runs the update.
        let material = output.material
        let geometry = output.geometry
        GeometryReader3D { proxy in
            RealityView { content in
                content.add(screen.root)
            } update: { content in
                guard let material, let geometry, let mesh = try? Meshes.screen() else {
                    screen.show(nil)
                    return
                }
                let bounds = content.convert(proxy.frame(in: .local), from: .local, to: .scene)
                screen.show(
                    ModelComponent(mesh: mesh, materials: [material]),
                    size: geometry.screenSize(maxWidth: bounds.extents.x, maxHeight: bounds.extents.y)
                )
            }
        }
        // No depth of its own: left to take what the window offers, the picture would lie
        // at the back of that and everything else of the window well in front of it.
        .frame(depth: 0)
    }
}

/// How the frames are packed and where the picture is shown.
struct PresentationMenu: View {
    let coordinator: PlaybackCoordinator

    var body: some View {
        let presentation = coordinator.presentation
        Menu {
            Section("Projection") {
                Picker("Projection", selection: binding(\.projection)) {
                    Text("Flat").tag(Projection.flat)
                    Text(verbatim: "180°").tag(Projection.dome180)
                    Text(verbatim: "360°").tag(Projection.sphere360)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
            Section {
                Picker("Picture", selection: binding(\.layout)) {
                    Text(verbatim: "2D").tag(StereoLayout.mono)
                    Text("Side by Side").tag(StereoLayout.sideBySide)
                    Text("Top and Bottom").tag(StereoLayout.overUnder)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if presentation.layout != .mono {
                    Toggle("Half Width or Height", isOn: Binding(
                        get: { presentation.packing == .half },
                        set: { isHalf in update { $0.packing = isHalf ? .half : .full } }
                    ))
                    Toggle("Swap Eyes", isOn: binding(\.swapsEyes))
                }
            }
            Section {
                if !presentation.isImmersive {
                    Toggle("Show Around Me", systemImage: "visionpro", isOn: Binding(
                        get: { coordinator.place == .space },
                        set: { coordinator.setPlace($0 ? .space : .window) }
                    ))
                }
                if coordinator.place == .space {
                    if !presentation.isImmersive {
                        Toggle("Dark Surroundings", systemImage: "moon", isOn: Binding(
                            get: { coordinator.darkensSurroundings },
                            set: { coordinator.darkensSurroundings = $0 }
                        ))
                    }
                    Toggle("Hand Gestures", systemImage: "hand.raised", isOn: Binding(
                        get: { coordinator.usesHandPoses },
                        set: { coordinator.usesHandPoses = $0 }
                    ))
                    Button("Recenter", systemImage: "scope") { coordinator.stage.recenter() }
                }
            }
        } label: {
            Label("Picture", systemImage: "view.3d")
        }
        .menuOrder(.fixed)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<Presentation, Value>) -> Binding<Value> {
        Binding(
            get: { coordinator.presentation[keyPath: keyPath] },
            set: { value in update { $0[keyPath: keyPath] = value } }
        )
    }

    private func update(_ change: (inout Presentation) -> Void) {
        var presentation = coordinator.presentation
        change(&presentation)
        coordinator.setPresentation(presentation)
    }
}
