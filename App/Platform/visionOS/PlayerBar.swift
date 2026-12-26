import SwiftUI

/// The player's controls on visionOS: one bar of glass. It hangs under the window while
/// the picture is in it, and is all the window shows while the picture is in the space.
///
/// The buttons are the system's borderless ones, 44 points across and 16 apart, which
/// the system takes as targets of 60; the accent color marks only what is on or chosen.
struct PlayerBar: View {
    let model: PlayerModel
    let coordinator: PlaybackCoordinator
    /// Whether the bar also says what is otherwise said over the picture: a notice,
    /// the passing messages, waiting. For when the picture is not in the window.
    var showsStatus = false

    static let width: CGFloat = 880
    // How long the bar stays once a menu was asked for: nothing tells when one closes.
    private static let menuTime = Duration.seconds(20)

    var body: some View {
        VStack(spacing: 6) {
            status
                .frame(height: 26)
            timeline
            HStack(spacing: 16) {
                Button("Close", systemImage: "xmark") { model.close() }
                PresentationMenu(coordinator: coordinator)
                    .simultaneousGesture(TapGesture().onEnded { model.keepControlsVisible(for: Self.menuTime) })
                Spacer(minLength: 0)
                transport
                Spacer(minLength: 0)
                tools
            }
            .labelStyle(BarLabelStyle())
            .buttonStyle(.borderless)
            .buttonBorderShape(.circle)
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .frame(width: Self.width)
        .glassBackgroundEffect(in: .rect(cornerRadius: 40, style: .continuous))
    }

    @ViewBuilder private var status: some View {
        Group {
            if showsStatus, let notice = model.notice {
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
            } else if showsStatus, let message = model.osd {
                Label(message.text, systemImage: message.symbol)
                    .monospacedDigit()
            } else {
                HStack(spacing: 10) {
                    if showsStatus, model.isWaiting {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(model.title)
                        .foregroundStyle(.secondary)
                        .truncationMode(.middle)
                }
            }
        }
        .font(.callout)
        .lineLimit(1)
    }

    private var timeline: some View {
        HStack(spacing: 16) {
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
                height: 44,
                onScrub: model.scrub(to:),
                onScrubEnded: model.endScrub
            )
            time(model.duration)
        }
    }

    private func time(_ seconds: Double) -> some View {
        Text(PlayerModel.format(time: seconds))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
    }

    private var transport: some View {
        HStack(spacing: 16) {
            if model.hasPrevious || model.hasNext {
                Button("Previous", systemImage: "backward.end.fill") { model.step(-1) }
                    .disabled(!model.hasPrevious)
            }
            Button("Back 10 Seconds", systemImage: "gobackward.10") { model.skip(-10) }
            PlayPauseButton(model: model)
            Button("Forward 10 Seconds", systemImage: "goforward.10") { model.skip(10) }
            if model.hasPrevious || model.hasNext {
                Button("Next", systemImage: "forward.end.fill") { model.step(1) }
                    .disabled(!model.hasNext)
            }
        }
    }

    private var tools: some View {
        HStack(spacing: 16) {
            Group {
                SubtitleMenu(model: model) {
                    Label("Subtitles", systemImage: "captions.bubble")
                }
                if model.audioTracks.count > 1 {
                    AudioMenu(model: model) {
                        Label("Audio", systemImage: "waveform")
                    }
                }
                SpeedMenu(model: model) {
                    Text(PlayerModel.format(speed: model.speed))
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(abs(model.speed - 1) < 0.001 ? AnyShapeStyle(.primary) : AnyShapeStyle(Theme.accent))
                        .frame(width: 44, height: 44)
                        .accessibilityLabel("Speed")
                }
            }
            .simultaneousGesture(TapGesture().onEnded { model.keepControlsVisible(for: Self.menuTime) })
            Button("Playlist and Chapters", systemImage: "list.bullet") { model.showContents() }
            Button("Adjustments", systemImage: "slider.horizontal.3") { model.showAdjustments() }
            PlaybackMenu(model: model)
                .simultaneousGesture(TapGesture().onEnded { model.keepControlsVisible(for: Self.menuTime) })
        }
    }
}

/// What is left of the bar while nothing is done with it and the picture is in the
/// space: the window cannot go away, so a small way back stays in it.
struct PlayerBarHandle: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 16) {
            PlayPauseButton(model: model)
            if let message = model.osd {
                Label(message.text, systemImage: message.symbol)
                    .labelStyle(.titleAndIcon)
                    .font(.callout.monospacedDigit())
                    .lineLimit(1)
            }
            Button("Show Controls", systemImage: "chevron.up") { model.keepControlsVisible() }
        }
        .labelStyle(BarLabelStyle())
        .buttonStyle(.borderless)
        .buttonBorderShape(.circle)
        .padding(8)
        .glassBackgroundEffect(in: .capsule)
    }
}

private struct PlayPauseButton: View {
    let model: PlayerModel

    var body: some View {
        Button(model.isPaused ? "Play" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") {
            model.togglePause()
        }
        .contentTransition(.symbolEffect(.replace))
        .font(.system(size: 26))
    }
}

/// A bar button's face: the icon alone, in the 44 points the system builds its target on.
private struct BarLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        Label {
            configuration.title
        } icon: {
            configuration.icon
                .font(.system(size: 20, weight: .medium))
                .frame(width: 44, height: 44)
        }
        .labelStyle(.iconOnly)
    }
}
