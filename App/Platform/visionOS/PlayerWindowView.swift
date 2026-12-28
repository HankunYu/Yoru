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
                WindowPicture(output: coordinator.output, screen: screen, model: model, outputLines: { [coordinator] in coordinator.diagnosticLines })
                    .modifier(PictureGestures(coordinator: coordinator, surface: screen))
            } else if let model {
                SpaceControls(model: model, coordinator: coordinator)
            }
        }
        .background { PlayerWindowShape(shape: shape).allowsHitTesting(false) }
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
        .ornament(
            visibility: model?.showsAdjustments == true ? .visible : .hidden,
            attachmentAnchor: .scene(.bottom), contentAlignment: .bottom
        ) {
            if let model {
                // The settings take the room their pages' names need, and less height
                // over a picture than with the picture away.
                let size = model.sidePanelContent == .adjustments
                    ? CGSize(width: AdjustmentPanel.floatingSize.width, height: AdjustmentPanel.floatingSize.height - (isInWindow ? 60 : 0))
                    : CGSize(width: 440, height: 520)
                SidePanel(model: model)
                    .environment(coordinator)
                    .environment(coordinator.picture)
                    .frame(width: size.width, height: size.height)
                    .frame(width: PlayerBar.width, alignment: .trailing)
                    // Clear of the bar, which hangs under the window's edge or lies
                    // along it inside. By padding: an ornament cuts off what is moved
                    // out of its bounds, and does not go by an alignment guide.
                    .padding(.bottom, isInWindow ? 0 : PlayerBar.height + 16)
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

private extension PlayerWindowView {
    /// How far under the window's edge the bar hangs.
    static let barDrop: CGFloat = 24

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
                Label(message.text, systemImage: message.symbol)
                    .font(.callout.monospacedDigit())
                    .lineLimit(1)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .glassBackgroundEffect(in: .capsule)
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
    let output: TextureOutput
    let screen: WindowScreen
    let model: PlayerModel?
    /// What the diagnostics say of the output.
    let outputLines: () -> [String]

    private static let messages = "messages"
    // How far in front of the screen the messages stand, in meters.
    private static let messagesLift: Float = 0.008

    var body: some View {
        // Read here, so that a new picture runs the update.
        let material = output.material
        let geometry = output.geometry
        GeometryReader3D { proxy in
            RealityView { content, attachments in
                content.add(screen.root)
                if let messages = attachments.entity(for: Self.messages) {
                    messages.position.z = Self.messagesLift
                    screen.root.addChild(messages)
                }
            } update: { content, _ in
                guard let material, let geometry, let mesh = try? Meshes.screen() else {
                    screen.show(nil)
                    return
                }
                let bounds = content.convert(proxy.frame(in: .local), from: .local, to: .scene)
                screen.show(
                    ModelComponent(mesh: mesh, materials: [material]),
                    size: geometry.screenSize(maxWidth: bounds.extents.x, maxHeight: bounds.extents.y)
                )
            } attachments: {
                Attachment(id: Self.messages) {
                    if let model {
                        // As large as the window: an attachment is only as large as
                        // what it holds.
                        PictureMessages(model: model, outputLines: outputLines)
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
