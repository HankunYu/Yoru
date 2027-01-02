import RealityKit
import SwiftUI

/// The player's window: the picture, with the controls on a bar under it that comes and
/// goes with a tap; or, with the picture in the immersive space, the bar alone.
struct PlayerWindowView: View {
    let coordinator: PlaybackCoordinator
    @State private var screen = WindowScreen()

    var body: some View {
        let model = coordinator.model
        let isInWindow = coordinator.place == .window
        ZStack {
            // Only while something plays. A playback that ends is in the window at once
            // by its place, while its last frames and mpv are let go of a moment later:
            // a picture made to surround the viewer was seen flat in the window for
            // that moment, still running (the user).
            if isInWindow, coordinator.isActive {
                WindowPicture(coordinator: coordinator, screen: screen, model: model)
                    .onDisappear { coordinator.lighting.detach(from: screen.root) }
                    .modifier(PictureGestures(coordinator: coordinator, surface: screen))
            } else if let model {
                SpaceControls(model: model, coordinator: coordinator)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification)) { _ in
            coordinator.thermalState = ProcessInfo.processInfo.thermalState
        }
        .background { PlayerWindowShape(shape: shape).allowsHitTesting(false) }
        .modifier(WindowMoves(coordinator: coordinator))
        // Under the window and clear of it: nothing lies over the picture. The system
        // moves its own bar and close button to under this one. With nothing done with
        // it the bar is gone altogether; a pinch on the picture brings it back.
        .ornament(
            visibility: isInWindow && model?.controlsVisible == true ? .visible : .hidden,
            attachmentAnchor: .scene(.bottom), contentAlignment: .top
        ) {
            if let model {
                PlayerBar(model: model, coordinator: coordinator)
                    .padding(.top, Self.barDrop)
            }
        }
        // The window that is only the controls leaves nothing behind either, not the
        // system's bar under it.
        .persistentSystemOverlays(isInWindow || model?.controlsVisible != false || model?.notice != nil ? .automatic : .hidden)
        // The panel stands over the bar's upper edge, at its right end, where the bar's
        // popover opens too: near the hand that asked for it. The bar stays with it.
        .onChange(of: model?.showsAdjustments == true, initial: true) { _, isShown in
            model?.holdControls(.panel, isShown)
        }
        // The list and the settings are a panel each, in a size of its own: one leaves
        // as the other comes, and neither turns into the other.
        .modifier(PanelOrnament(
            coordinator: coordinator, panel: .contents, size: CGSize(width: 480, height: 560), isInWindow: isInWindow
        ))
        // As wide as its pages' names need side by side in every language of the app. As
        // high with the picture away as over it: choosing 180° for a flat picture sends
        // it away, and what is chosen next should not move from under the eye.
        .modifier(PanelOrnament(
            coordinator: coordinator, panel: .adjustments, size: CGSize(width: 640, height: 600), isInWindow: isInWindow
        ))
        .ornament(attachmentAnchor: .scene(.top), contentAlignment: .bottom) {
            FadingContent(isShown: coordinator.showsHDRTip, size: Self.tipSize) {
                HDRTip(coordinator: coordinator)
                    .padding(.bottom, Self.barDrop)
            }
        }
        // With the picture away there is nowhere else for them: at the head of the
        // window, which is empty then, and inside it.
        .ornament(
            visibility: !isInWindow && model?.showsDiagnostics == true ? .visible : .hidden,
            attachmentAnchor: .scene(.top), contentAlignment: .top
        ) {
            if let model {
                PlayerDiagnostics(model: model, environmentLines: { coordinator.diagnosticLines })
                    .frame(width: PlayerBar.width)
                    .padding(.top, 20)
            }
        }
    }
}

/// Tells when the window is moved in the room. The system says nothing of its bar being
/// held, but it does say where the window is, in the shared space too. Asked for that while
/// the controls are there, as well as told: a window carried about need not be laid out.
private struct WindowMoves: ViewModifier {
    let coordinator: PlaybackCoordinator

    // In meters: less than a hand moves it, and more than a window at rest may seem to.
    private static let least: Float = 0.005
    @State private var told = Carrying(least: Self.least)

    private var isWatched: Bool { coordinator.model?.controlsVisible == true }

    func body(content: Content) -> some View {
        content
            .onGeometryChange3D(for: SIMD3<Float>?.self, of: Self.place) { place in
                if told.record(place) { coordinator.controlsCarried(by: .told) }
            }
            .background {
                GeometryReader3D { proxy in
                    Color.clear
                        .task(id: isWatched) {
                            guard isWatched else { return }
                            var found = Carrying(least: Self.least)
                            while !Task.isCancelled {
                                if found.record(Self.place(proxy)) { coordinator.controlsCarried(by: .found) }
                                try? await Task.sleep(for: .milliseconds(250))
                            }
                        }
                        .onChange(of: isWatched) { _, isWatched in
                            guard !isWatched, coordinator.model != nil else { return }
                            coordinator.controlsDidHide(windowPlace: Self.place(proxy).map { "\($0)" } ?? "no known place")
                        }
                }
                .allowsHitTesting(false)
            }
    }

    private nonisolated static func place(_ proxy: GeometryProxy3D) -> SIMD3<Float>? {
        guard let place = try? proxy.coordinateSpace3D().convert(value: Point3D.zero, to: .worldReference) else { return nil }
        return SIMD3<Float>(place.vector)
    }
}

/// What comes and goes in an ornament: made when it is shown, and faded both ways. An
/// ornament that is itself hidden and shown keeps its old content and cuts.
private struct FadingContent<Content: View>: View {
    let isShown: Bool
    let size: CGSize
    @ViewBuilder let content: Content
    // The ornament cuts off what is outside its content's size, and a view that is
    // leaving no longer counts for that: its room is kept until it has faded.
    @State private var keepsRoom = false

    private static var fade: Double { 0.2 }

    var body: some View {
        let hasRoom = isShown || keepsRoom
        ZStack {
            if isShown {
                content.transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: Self.fade), value: isShown)
        .frame(height: hasRoom ? size.height : nil, alignment: .bottom)
        .frame(width: hasRoom ? size.width : nil)
        .task(id: isShown) {
            if isShown {
                keepsRoom = true
            } else {
                try? await Task.sleep(for: .seconds(Self.fade + 0.1))
                if !Task.isCancelled { keepsRoom = false }
            }
        }
    }
}

/// One of the panels over the bar's right end, there while the model shows it. It is made
/// when it is opened, so that it opens on what the file has by then.
private struct PanelOrnament: ViewModifier {
    let coordinator: PlaybackCoordinator
    let panel: SidePanelContent
    let size: CGSize
    let isInWindow: Bool

    func body(content: Content) -> some View {
        let model = coordinator.model
        // Clear of the bar, which hangs under the window's edge or lies along it inside.
        // By padding: an ornament does not go by an alignment guide.
        let clearance = isInWindow ? 0 : PlayerBar.height + 16
        let isShown = model?.showsAdjustments == true && model?.sidePanelContent.panel == panel
        content
            .ornament(attachmentAnchor: .scene(.bottom), contentAlignment: .bottom) {
                FadingContent(isShown: isShown, size: CGSize(width: PlayerBar.width, height: size.height + clearance)) {
                    if let model {
                        SidePanel(model: model, content: model.sidePanelContent)
                            .environment(coordinator)
                            .environment(coordinator.picture)
                            .frame(width: size.width, height: size.height)
                            .frame(width: PlayerBar.width, alignment: .trailing)
                            .padding(.bottom, clearance)
                    }
                }
            }
    }
}

private extension PlayerWindowView {
    /// How far under the window's edge the bar hangs.
    static let barDrop: CGFloat = 24
    /// The most the word on HDR takes over the window.
    static let tipSize = CGSize(width: 680, height: 260)

    var shape: PlayerWindowShape.Shape {
        if coordinator.place == .space { return .controls }
        // Not resized for a playback that is over.
        guard coordinator.isActive else { return .unchanged }
        return coordinator.output.geometry.map { .picture(aspect: CGFloat($0.eyeAspect)) } ?? .unchanged
    }
}

/// What is said over the picture in the window: waiting, the passing messages, a notice.
///
/// Shown as an attachment of the picture's scene, a little in front of the screen. As
/// a view laid over the `RealityView` it was seen for the moment it took to appear and
/// then lay behind the picture, however far it was moved forward (the user: the mark
/// of a held speed and of a scrub came and went; the simulator, with a message held
/// for half a minute: gone within a second while the model still had it).
private struct PictureMessages: View {
    let model: PlayerModel
    /// What the diagnostics say of the output.
    let outputLines: () -> [String]

    var body: some View {
        ZStack {
            PlayerBackdrop(model: model, environmentLines: outputLines, darkensBehindControls: false)
                .allowsHitTesting(false)
            PlayerNoticeCard(model: model)
        }
    }
}

/// The window with the picture in the space: the bar along its lower edge, or while
/// nothing is done with it nothing at all but a passing message there. The rest of the
/// window is empty, and is what keeps the bar low (`PlayerWindowShape.spaceSize`). The
/// window keeps its size, so nothing jumps; a pinch on the picture brings the bar back.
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
            } else if let message = model.osd {
                // What a gesture on the picture did, said where the bar would say it.
                OSDPill(message: message)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.easeInOut(duration: 0.25), value: isExpanded)
        .animation(.easeInOut(duration: 0.2), value: model.osd?.text)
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
    let coordinator: PlaybackCoordinator
    let screen: WindowScreen
    let model: PlayerModel?

    private static let messages = "messages"
    // How far in front of the screen the messages stand, in meters.
    private static let messagesLift: Float = 0.008

    var body: some View {
        // Read here, so that a new picture runs the update.
        let material = coordinator.output.material
        let geometry = coordinator.output.geometry
        let budget = coordinator.lightBudget
        let strength = coordinator.lightStrength
        GeometryReader3D { proxy in
            RealityView { content, attachments in
                content.add(screen.root)
                if let messages = attachments.entity(for: Self.messages) {
                    messages.position.z = Self.messagesLift
                    screen.root.addChild(messages)
                }
            } update: { content, _ in
                guard let material, let geometry, let mesh = try? Meshes.screen() else {
                    coordinator.lighting.detach(from: screen.root)
                    screen.show(nil)
                    return
                }
                let bounds = content.convert(proxy.frame(in: .local), from: .local, to: .scene)
                let size = geometry.screenSize(maxWidth: bounds.extents.x, maxHeight: bounds.extents.y)
                screen.show(ModelComponent(mesh: mesh, materials: [material]), size: size)
                if let budget {
                    coordinator.lighting.show(strength: strength, budget: budget, geometry: geometry,
                                              size: size, anchoredTo: screen.root)
                } else {
                    coordinator.lighting.detach(from: screen.root)
                }
            } attachments: {
                Attachment(id: Self.messages) {
                    if let model {
                        // As large as the window: an attachment is only as large as
                        // what it holds.
                        PictureMessages(model: model, outputLines: { coordinator.diagnosticLines })
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                }
            }
        }
        // No depth of its own: left to take what the window offers, the picture would lie
        // at the back of that and everything else of the window well in front of it.
        .frame(depth: 0)
    }
}
