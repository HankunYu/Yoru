import RealityKit
import SwiftUI

/// The app's window while something plays: the picture with the controls over it, or,
/// with the picture in the immersive space, the controls alone.
struct PlayerWindowView: View {
    let coordinator: PlaybackCoordinator

    var body: some View {
        ZStack {
            if coordinator.place == .window {
                WindowPicture(output: coordinator.output)
                if let session = coordinator.session {
                    TouchSurface(session: session)
                }
            }
            if let model = coordinator.model {
                PlayerOverlay(model: model, coordinator: coordinator)
            }
        }
        .glassBackgroundEffect(displayMode: coordinator.place == .space ? .always : .never)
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

/// The controls: over the picture, coming and going with a tap, or standing on their own
/// while the picture is in the space.
private struct PlayerOverlay: View {
    let model: PlayerModel
    let coordinator: PlaybackCoordinator

    var body: some View {
        let showsControls = model.controlsVisible || model.hasDedicatedControlArea
        ZStack {
            PlayerBackdrop(model: model, environmentLines: { [] })
                .allowsHitTesting(false)
            Group {
                VStack(spacing: 0) {
                    PlayerTopBar(model: model) {
                        PresentationMenu(coordinator: coordinator)
                    }
                    Spacer(minLength: 0)
                    PlayerBottomBar(model: model)
                }
                PlayerTransport(model: model)
            }
            .opacity(showsControls ? 1 : 0)
            .allowsHitTesting(showsControls)
            .animation(.easeInOut(duration: 0.25), value: showsControls)
            PlayerNoticeCard(model: model)
        }
        // In front of the picture, which lies in the window's plane.
        .offset(z: 12)
        .ornament(
            visibility: model.showsAdjustments ? .visible : .hidden,
            attachmentAnchor: .scene(.trailing), contentAlignment: .leading
        ) {
            // Beside the window it has no picture behind it, so it gets the system's glass.
            SidePanel(model: model)
                .frame(width: 380, height: 560)
                .glassBackgroundEffect(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(.leading, 20)
        }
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
        .buttonStyle(GlassCircleButtonStyle())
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
