import SwiftUI

/// Top bar: close, title and the playback menu.
struct PlayerTopBar: View {
    let model: PlayerModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        HStack(spacing: 12) {
            Button("Close", systemImage: "xmark") { model.close() }
                .buttonStyle(GlassCircleButtonStyle())

            Text(model.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .shadow(color: Theme.controlShadow, radius: 6, y: 1)
                .frame(maxWidth: .infinity, alignment: .leading)

            PlaybackMenu(model: model)
        }
        .padding(.horizontal, ControlMetrics.edgeInset(horizontalSizeClass))
        .padding(.top, ControlMetrics.topInset(horizontalSizeClass))
        .padding(.bottom, 8)
    }
}

/// Distance of the control rows from the screen edges.
///
/// Large displays (the iPhone Duo's inner screen) report no safe-area inset at the top or
/// sides, yet have generously rounded corners, so the rows need more room there than the
/// safe area asks for.
enum ControlMetrics {
    static func edgeInset(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 30 : 16
    }

    static func topInset(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 22 : 8
    }

    static func bottomInset(_ sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 14 : 8
    }
}

/// Overlays that are rarely needed: mpv's statistics and Yoru's diagnostics.
struct PlaybackMenu: View {
    let model: PlayerModel

    var body: some View {
        Menu {
            Button("File Info", systemImage: "info.circle") { model.showInfo() }
            Toggle("Statistics", systemImage: "chart.bar.xaxis", isOn: Binding(
                get: { model.showsStats },
                set: { _ in model.toggleStats() }
            ))
            if model.offersDiagnostics {
                Toggle("Diagnostics", systemImage: "stethoscope", isOn: Binding(
                    get: { model.showsDiagnostics },
                    set: { model.showsDiagnostics = $0 }
                ))
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .buttonStyle(GlassCircleButtonStyle())
        .simultaneousGesture(TapGesture().onEnded { model.keepControlsVisible() })
    }
}

/// The same actions in the middle of the picture or beside the seek bar.
struct PlayerTransport: View {
    let model: PlayerModel

    var body: some View {
        switch model.controlsLayout {
        case .centered:
            buttons
                .buttonStyle(.plain)
                .shadow(color: Theme.controlShadow, radius: 12, y: 2)
                .padding(20)
        case .bottom:
            buttons
                .buttonStyle(BarButtonStyle())
                .padding(.horizontal, 6)
                .surface(in: .capsule)
        }
    }

    private var buttons: some View {
        let compact = model.controlsLayout == .bottom
        let hasPlaylist = model.hasPrevious || model.hasNext
        return HStack(spacing: compact ? 0 : (hasPlaylist ? 30 : 44)) {
            if hasPlaylist {
                Button("Previous", systemImage: "backward.end.fill") { model.step(-1) }
                    .font(.system(size: compact ? 15 : 22, weight: .medium))
                    .disabled(!model.hasPrevious)
                    .opacity(model.hasPrevious ? 1 : 0.35)
            }
            Button("Back 10 Seconds", systemImage: "gobackward.10") { model.skip(-10) }
                .font(.system(size: compact ? 19 : 30, weight: .medium))

            Button(model.isPaused ? "Play" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") {
                model.togglePause()
            }
            .font(.system(size: compact ? 21 : 52, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: compact ? nil : 72, height: compact ? nil : 72)

            Button("Forward 10 Seconds", systemImage: "goforward.10") { model.skip(10) }
                .font(.system(size: compact ? 19 : 30, weight: .medium))
            if hasPlaylist {
                Button("Next", systemImage: "forward.end.fill") { model.step(1) }
                    .font(.system(size: compact ? 15 : 22, weight: .medium))
                    .disabled(!model.hasNext)
                    .opacity(model.hasNext ? 1 : 0.35)
            }
        }
        .labelStyle(.iconOnly)
        .foregroundStyle(.white)
    }

    private struct BarButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .opacity(configuration.isPressed ? 0.7 : 1)
        }
    }
}

/// Keep the seek bar usable as the window narrows by moving buttons above it.
struct PlayerBottomBar: View {
    let model: PlayerModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                if model.controlsLayout == .bottom {
                    PlayerTransport(model: model)
                }
                seekCapsule
                    .frame(minWidth: 300)
                QuickPanel(model: model)
            }
            if model.controlsLayout == .bottom {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        PlayerTransport(model: model)
                        Spacer(minLength: 0)
                        QuickPanel(model: model)
                    }
                    seekCapsule
                }
            }
            VStack(alignment: .trailing, spacing: 10) {
                if model.controlsLayout == .bottom {
                    PlayerTransport(model: model)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                QuickPanel(model: model)
                seekCapsule
            }
        }
        .frame(maxWidth: model.controlsLayout == .bottom ? 920 : 760)
        .padding(.horizontal, ControlMetrics.edgeInset(horizontalSizeClass))
        .padding(.bottom, ControlMetrics.bottomInset(horizontalSizeClass))
    }

    private var seekCapsule: some View {
        HStack(spacing: 14) {
            // As wide as the duration, which the position never outgrows, so the bar keeps
            // its length when the position gains a digit (9:59 to 10:00).
            timeLabel(model.duration)
                .hidden()
                .overlay(alignment: .trailing) { timeLabel(model.position) }
            SeekBar(
                position: model.position,
                duration: model.duration,
                bufferedEnd: model.bufferedEnd,
                marks: model.chapters.map(\.time),
                onScrub: model.scrub(to:),
                onScrubEnded: model.endScrub
            )
            timeLabel(model.duration)
        }
        .padding(.horizontal, 20)
        .frame(height: 44)
        .surface(in: .capsule)
    }

    private func timeLabel(_ seconds: Double) -> some View {
        Text(PlayerModel.format(time: seconds))
            .font(.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.9))
            .fixedSize()
    }
}

/// The things changed most while watching, one tap away: subtitles, audio, speed.
private struct QuickPanel: View {
    let model: PlayerModel

    var body: some View {
        HStack(spacing: 2) {
            SubtitleMenu(model: model) {
                item(Image(systemName: "captions.bubble"), label: "Subtitles")
            }
            if model.audioTracks.count > 1 {
                AudioMenu(model: model) {
                    item(Image(systemName: "waveform"), label: "Audio")
                }
            }
            SpeedMenu(model: model) {
                item(
                    Text(PlayerModel.format(speed: model.speed))
                        .font(.footnote.weight(.semibold).monospacedDigit()),
                    label: "Speed"
                )
            }
            Button { model.showContents() } label: {
                item(Image(systemName: "list.bullet"), label: "Playlist and Chapters")
            }
            Button { model.showAdjustments() } label: {
                item(Image(systemName: "slider.horizontal.3"), label: "Adjustments")
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .frame(height: 44)
        .surface(in: .capsule)
        .simultaneousGesture(TapGesture().onEnded { model.keepControlsVisible() })
    }

    private func item(_ content: some View, label: LocalizedStringKey) -> some View {
        content
            .font(.system(size: 16, weight: .medium))
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(label)
    }
}

/// Picks the subtitle track, or none.
struct SubtitleMenu<Label: View>: View {
    let model: PlayerModel
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            Toggle("Off", isOn: Binding(
                get: { !model.subtitleTracks.contains(where: \.isSelected) },
                set: { _ in model.select(nil, kind: .sub) }
            ))
            TrackItems(model: model, tracks: model.subtitleTracks, kind: .sub)
        } label: {
            label
        }
        .menuOrder(.fixed)
    }
}

/// Picks the audio track.
struct AudioMenu<Label: View>: View {
    let model: PlayerModel
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            TrackItems(model: model, tracks: model.audioTracks, kind: .audio)
        } label: {
            label
        }
        .menuOrder(.fixed)
    }
}

/// Picks the playback speed.
struct SpeedMenu<Label: View>: View {
    let model: PlayerModel
    @ViewBuilder let label: Label

    var body: some View {
        Menu {
            ForEach(PlayerModel.speeds, id: \.self) { speed in
                Toggle(PlayerModel.format(speed: speed), isOn: Binding(
                    get: { abs(model.speed - speed) < 0.001 },
                    set: { _ in model.setSpeed(speed) }
                ))
            }
        } label: {
            label
        }
        .menuOrder(.fixed)
    }
}

private struct TrackItems: View {
    let model: PlayerModel
    let tracks: [MediaTrack]
    let kind: MediaTrack.Kind

    var body: some View {
        ForEach(tracks) { track in
            Toggle(track.displayName, isOn: Binding(
                get: { track.isSelected },
                set: { _ in model.select(track, kind: kind) }
            ))
        }
    }
}

/// A circular glass icon button.
struct GlassCircleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .surface(in: .circle, isInteractive: true)
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
