import RealityKit
import SwiftUI

/// The app's window while something plays: the picture, with the controls on a bar under
/// it that comes and goes with a tap; or, with the picture in the immersive space, the
/// bar alone.
struct PlayerWindowView: View {
    let coordinator: PlaybackCoordinator

    var body: some View {
        let model = coordinator.model
        let isInWindow = coordinator.place == .window
        ZStack {
            if isInWindow {
                WindowPicture(output: coordinator.output)
                if let session = coordinator.session {
                    TouchSurface(session: session)
                }
                if let model {
                    PictureMessages(model: model)
                }
            } else if let model {
                SpaceControls(model: model, coordinator: coordinator)
            }
        }
        // Under the window and clear of it: nothing lies over the picture.
        .ornament(
            visibility: isInWindow && model?.controlsVisible == true ? .visible : .hidden,
            attachmentAnchor: .scene(.bottom), contentAlignment: .top
        ) {
            if let model {
                PlayerBar(model: model, coordinator: coordinator)
                    .padding(.top, 24)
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

/// The picture on a flat screen in the window's plane, as large as fits.
private struct WindowPicture: View {
    let output: TextureOutput
    @State private var screen = ModelEntity()

    var body: some View {
        // Read here, so that a new picture runs the update.
        let material = output.material
        let geometry = output.geometry
        GeometryReader3D { proxy in
            RealityView { content in
                content.add(screen)
            } update: { content in
                guard let material, let geometry, let mesh = try? Meshes.screen() else {
                    screen.model = nil
                    return
                }
                let bounds = content.convert(proxy.frame(in: .local), from: .local, to: .scene)
                let size = geometry.screenSize(maxWidth: bounds.extents.x, maxHeight: bounds.extents.y)
                screen.model = ModelComponent(mesh: mesh, materials: [material])
                screen.scale = [size.x, size.y, 1]
            }
        }
        // No depth of its own: left to take what the window offers, the picture would lie
        // at the back of that and everything else of the window well in front of it.
        .frame(depth: 0)
    }
}

/// Takes the touches on the picture and passes them on as the keys the bindings name,
/// as on iOS: a tap, a double tap by thirds, a drag along the picture to scrub, a hold.
private struct TouchSurface: UIViewRepresentable {
    let session: PlayerSession

    final class Coordinator {
        var session: PlayerSession?
        var input: TouchInput?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let coordinator = context.coordinator
        coordinator.session = session
        coordinator.input = TouchInput(
            view: view,
            send: { [weak coordinator] key in coordinator?.session?.player?.command("keypress", key.rawValue) },
            scrub: { [weak coordinator] scrub in coordinator?.session?.model.handle(scrub) },
            holdEnded: { [weak coordinator] in coordinator?.session?.model.endHoldSpeed() }
        )
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.session = session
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
