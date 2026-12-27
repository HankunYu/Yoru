import SwiftUI

/// The player's controls on visionOS: one low bar of glass, as IINA has its bar along
/// the bottom. It hangs under the window while the picture is in it, and is all the
/// window shows while the picture is in the space. While nothing is done with it, it
/// is not there at all.
///
/// On it is only what playing takes: back and forward, play, the place in the file,
/// and three ways on: the tracks, the list, the settings. Everything else is in the
/// panel beside the picture. At its start is the way out, back to the browser; it does
/// what the window's own close button under the bar does (the user wanted both).
///
/// The buttons are 44 points across and 18 apart, and show that they are looked at the
/// app's own way (`GazeHighlight`); the accent color marks only the place in the file.
struct PlayerBar: View {
    let model: PlayerModel
    let coordinator: PlaybackCoordinator
    /// Whether the bar also says what is otherwise said over the picture: a notice,
    /// the passing messages, waiting. For when the picture is not in the window.
    var showsStatus = false

    static let width: CGFloat = 900
    /// The row's height: the seek bar's and the space around it.
    static let height: CGFloat = 68

    // Whether the tracks are being chosen from; the bar stays while they are.
    @State private var showsTracks = false
    @State private var isSeekHeld = false

    var body: some View {
        VStack(spacing: 10) {
            if showsStatus {
                status
            }
            HStack(spacing: 18) {
                Button("Close", systemImage: "chevron.left") { coordinator.close() }
                    // Apart from what plays: it ends it.
                    .padding(.trailing, 10)
                Button("Back 10 Seconds", systemImage: "gobackward.10") { model.skip(-10) }
                PlayPauseButton(model: model)
                Button("Forward 10 Seconds", systemImage: "goforward.10") { model.skip(10) }
                timeline
                BarMenuButton(isPresented: $showsTracks) {
                    TrackChoices(model: model) { showsTracks = false }
                } label: {
                    Label("Subtitles and Audio", systemImage: "captions.bubble")
                }
                Button("Playlist and Chapters", systemImage: "list.bullet") { model.showContents() }
                Button("Settings", systemImage: "gearshape") { model.showAdjustments() }
            }
            .labelStyle(BarLabelStyle())
            .buttonStyle(GazeButtonStyle())
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(width: Self.width)
            .glassBackgroundEffect(in: .capsule)
        }
        .onChange(of: showsTracks) { _, isShown in model.holdControls(.menu, isShown) }
        .onDisappear {
            model.holdControls(.menu, false)
            model.holdControls(.seek, false)
        }
    }

    /// A line over the bar, there only while there is something to say.
    @ViewBuilder private var status: some View {
        Group {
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
            } else if let message = model.osd {
                Label(message.text, systemImage: message.symbol)
                    .monospacedDigit()
            } else if model.isWaiting {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .glassBackgroundEffect(in: .capsule)
    }

    private var timeline: some View {
        HStack(spacing: 14) {
            // As wide as the duration, which the position never outgrows, so the bar
            // keeps its length when the position gains a digit.
            time(model.duration)
                .hidden()
                // Held, the number is where the pinch is taking the film: it stands out.
                .overlay(alignment: .trailing) {
                    time(model.position)
                        .foregroundStyle(isSeekHeld ? .primary : .secondary)
                }
            SeekBar(
                position: model.position,
                duration: model.duration,
                bufferedEnd: model.bufferedEnd,
                marks: model.chapters.map(\.time),
                // Room of 60 points to be looked at, in a row that stays 44 high.
                height: 60,
                onScrub: model.scrub(to:),
                onScrubEnded: model.endScrub,
                onHoldChanged: { isHeld in
                    isSeekHeld = isHeld
                    model.holdControls(.seek, isHeld)
                }
            )
            .padding(.vertical, -8)
            time(model.duration)
        }
        .padding(.horizontal, 6)
    }

    private func time(_ seconds: Double) -> some View {
        Text(PlayerModel.format(time: seconds))
            .font(.callout.monospacedDigit())
            .foregroundStyle(.secondary)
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
