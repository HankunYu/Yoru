import SwiftUI

/// The player's controls on visionOS: one low bar of glass, as IINA has its bar along
/// the bottom. It hangs under the window while the picture is in it, and is all the
/// window shows while the picture is in the space. While nothing is done with it, it
/// is not there at all.
///
/// On it is only what playing takes: back and forward, play, the place in the file,
/// and the ways on: the scenes, the tracks, the list, the adjustments. Everything else is
/// in the panel beside the picture. At its start is the way out, back to the browser; it does
/// what the window's own close button under the bar does (the user wanted both).
///
/// The buttons are the system's, lit its way when looked at. Those that open something
/// are switches, which stay lit while it is open. The accent color marks only the place in
/// the file.
struct PlayerBar: View {
    let model: PlayerModel
    let coordinator: PlaybackCoordinator
    /// Whether the bar also says what is otherwise said over the picture: a notice,
    /// the passing messages, waiting. For when the picture is not in the window.
    var showsStatus = false

    static let width: CGFloat = 1000
    static let height: CGFloat = 72
    /// How much the glass is darkened: what is on it is white, and with the picture in the
    /// space the glass takes the color of whatever is behind it, snow included. Over a
    /// picture all white this leaves the symbols a contrast of 3.4 to 1 (0.18 left 2.5).
    static let shade = 0.3

    private enum Choice {
        case scene, tracks
    }

    // What is being chosen from in a popover; the bar stays while one is open.
    @State private var choice: Choice?

    var body: some View {
        VStack(spacing: 10) {
            if showsStatus {
                status
            }
            HStack(spacing: 16) {
                Button("Close", systemImage: "chevron.left") { coordinator.close() }
                    // Apart from what plays: it ends it.
                    .padding(.trailing, 8)
                SkipButton(model: model, direction: .backward)
                PlayPauseButton(model: model)
                SkipButton(model: model, direction: .forward)
                timeline
                // A picture all around the viewer has nothing else around it.
                if coordinator.hasScenes {
                    Toggle("Scene", systemImage: "mountain.2", isOn: isChoosing(.scene))
                        .popover(isPresented: isChoosing(.scene), arrowEdge: .bottom) {
                            SceneChoices(coordinator: coordinator) { choice = nil }
                        }
                        .onDisappear { if choice == .scene { choice = nil } }
                }
                Toggle("Subtitles and Audio", systemImage: "captions.bubble", isOn: isChoosing(.tracks))
                    .popover(isPresented: isChoosing(.tracks), arrowEdge: .bottom) {
                        TrackChoices(model: model) { choice = nil }
                    }
                Toggle("Playlist and Chapters", systemImage: "list.bullet", isOn: isOpen(.contents))
                // Not the gear: in the browser that is the app's settings.
                Toggle("Adjustments", systemImage: "slider.horizontal.3", isOn: isOpen(.adjustments))
            }
            .labelStyle(BarLabelStyle())
            .toggleStyle(.button)
            .buttonStyle(.borderless)
            .buttonBorderShape(.circle)
            .padding(.horizontal, 20)
            .frame(width: Self.width, height: Self.height)
            .background(.black.opacity(Self.shade), in: .capsule)
            .glassBackgroundEffect(in: .capsule)
        }
        .onChange(of: choice) { _, choice in
            // It opens where the panel stands: one of them at a time.
            if choice != nil { model.hideAdjustments() }
            model.holdControls(.menu, choice != nil)
        }
        .onDisappear {
            model.holdControls(.menu, false)
        }
    }

    /// Whether a panel is open, for the switch that opens and closes it.
    private func isOpen(_ content: SidePanelContent) -> Binding<Bool> {
        Binding {
            model.showsAdjustments && model.sidePanelContent.panel == content.panel
        } set: { _ in
            choice = nil
            model.togglePanel(content)
        }
    }

    private func isChoosing(_ wanted: Choice) -> Binding<Bool> {
        Binding {
            choice == wanted
        } set: { isShown in
            if isShown { choice = wanted } else if choice == wanted { choice = nil }
        }
    }

    /// A line over the bar, there only while there is something to say.
    @ViewBuilder private var status: some View {
        if let notice = model.notice {
            HStack(spacing: 12) {
                Label(notice.title, systemImage: notice.symbol)
                if let detail = notice.detail {
                    Text(detail)
                        .foregroundStyle(.secondary)
                }
                if notice.offersRetry {
                    Button("Try Again", systemImage: "arrow.clockwise") { model.retry() }
                        .controlSize(.small)
                }
            }
            .modifier(StatusCapsule())
        } else if let message = model.osd {
            OSDPill(message: message)
        } else if model.isWaiting {
            ProgressView()
                .controlSize(.small)
                .modifier(StatusCapsule())
        }
    }

    private var timeline: some View {
        HStack(spacing: 14) {
            // As wide as the duration, which the position never outgrows, so the bar
            // keeps its length when the position gains a digit.
            time(model.duration)
                .hidden()
                .overlay(alignment: .trailing) { time(model.position) }
            SeekBar(
                position: model.position,
                duration: model.duration,
                bufferedEnd: model.bufferedEnd,
                marks: model.chapters.map(\.time),
                // Room of 60 points to be looked at, in a row that stays 44 high.
                height: 60,
                onScrub: model.scrub(to:),
                onScrubEnded: model.endScrub,
                onHoldChanged: { model.holdControls(.seek, $0) }
            )
            .padding(.vertical, -8)
            time(model.duration)
        }
        .padding(.horizontal, 6)
    }

    /// Plain white: the system's secondary style lets the color behind the glass through,
    /// and over a blue picture could hardly be read.
    private func time(_ seconds: Double) -> some View {
        Text(PlayerModel.format(time: seconds))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.white)
            .fixedSize()
    }
}

private struct PlayPauseButton: View {
    let model: PlayerModel

    var body: some View {
        Button(model.isPaused ? "Play" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") {
            model.togglePause()
        }
        .contentTransition(.symbolEffect(.replace))
        .labelStyle(BarLabelStyle(symbolSize: 28, target: 56))
    }
}

/// A bar button's face: the icon alone, in the 44 points the system builds its target on;
/// play is larger.
private struct BarLabelStyle: LabelStyle {
    var symbolSize: CGFloat = 20
    var target: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon
                .font(.system(size: symbolSize, weight: .medium))
                .frame(width: target, height: target)
        }
        .labelStyle(.iconOnly)
    }
}

/// What a line over the bar lies on.
private struct StatusCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.callout)
            .lineLimit(1)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .floatingSurface(in: .capsule)
    }
}
