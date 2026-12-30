import SwiftUI

/// Top bar: close, title, whatever the platform adds, and the playback menu.
struct PlayerTopBar<Accessory: View>: View {
    let model: PlayerModel
    @ViewBuilder var accessory: Accessory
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

            accessory
            PlaybackMenu(model: model)
                .buttonStyle(GlassCircleButtonStyle())
                .simultaneousGesture(TapGesture().onEnded { model.keepControlsVisible() })
        }
        .padding(.horizontal, ControlMetrics.edgeInset(horizontalSizeClass))
        .padding(.top, ControlMetrics.topInset(horizontalSizeClass))
        .padding(.bottom, 8)
    }
}

extension PlayerTopBar where Accessory == EmptyView {
    init(model: PlayerModel) {
        self.init(model: model) { EmptyView() }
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
    }
}

struct SkipIntervalChoices: View {
    var body: some View {
        ForEach(SkipInterval.allCases, id: \.self) { interval in
            Text("\(interval.rawValue) Seconds").tag(interval)
        }
    }
}

struct SkipButton: View {
    let model: PlayerModel
    let direction: PlayerModel.SkipDirection

    var body: some View {
        let seconds = model.skipInterval.rawValue
        Button { model.skip(direction) } label: {
            switch direction {
            case .backward:
                Label("Back \(seconds) Seconds", systemImage: "gobackward.\(seconds)")
            case .forward:
                Label("Forward \(seconds) Seconds", systemImage: "goforward.\(seconds)")
            }
        }
    }
}

/// The same actions in the middle of the picture or beside the seek bar.
struct PlayerTransport: View {
    let model: PlayerModel
    let layout: PlaybackControlsLayout

    private var hasPlaylist: Bool { model.hasPrevious || model.hasNext }

    var body: some View {
        switch layout {
        case .centered:
            buttons(spacing: hasPlaylist ? 30 : 44, step: 22, skip: 30, play: 52, playFrame: 72)
                .buttonStyle(.plain)
                .shadow(color: Theme.controlShadow, radius: 12, y: 2)
                .padding(20)
        case .bottom:
            buttons(spacing: 0, step: 15, skip: 19, play: 21)
                .buttonStyle(BarButtonStyle())
                .padding(.horizontal, 6)
                .surface(in: .capsule)
        }
    }

    private func buttons(spacing: CGFloat, step: CGFloat, skip: CGFloat, play: CGFloat, playFrame: CGFloat? = nil) -> some View {
        HStack(spacing: spacing) {
            if hasPlaylist {
                Button("Previous", systemImage: "backward.end.fill") { model.step(-1) }
                    .font(.system(size: step, weight: .medium))
                    .disabled(!model.hasPrevious)
                    .opacity(model.hasPrevious ? 1 : 0.35)
            }
            SkipButton(model: model, direction: .backward)
                .font(.system(size: skip, weight: .medium))

            Button(model.isPaused ? "Play" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") {
                model.togglePause()
            }
            .font(.system(size: play, weight: .medium))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: playFrame, height: playFrame)

            SkipButton(model: model, direction: .forward)
                .font(.system(size: skip, weight: .medium))
            if hasPlaylist {
                Button("Next", systemImage: "forward.end.fill") { model.step(1) }
                    .font(.system(size: step, weight: .medium))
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

/// Bottom row: the optional transport, the seek capsule and the quick panel.
struct PlayerBottomBar: View {
    let model: PlayerModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        let transport = model.controlsLayout == .bottom ? PlayerTransport(model: model, layout: .bottom) : nil
        // Side by side where there is room; on a narrow display (an iPhone held upright)
        // the quick panel would leave the seek bar no length, so it goes on a row of its own
        // above the seek bar, which stays at the bottom edge.
        // The optional transport shares that row with the quick panel when it fits.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                transport
                seekCapsule
                    .frame(minWidth: 300)
                QuickPanel(model: model)
            }
            if let transport {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        transport
                        Spacer(minLength: 0)
                        QuickPanel(model: model)
                    }
                    seekCapsule
                }
            }
            VStack(alignment: .trailing, spacing: 10) {
                // With playlist buttons on a portrait iPhone, the two capsules need separate rows.
                if let transport {
                    transport.frame(maxWidth: .infinity, alignment: .leading)
                }
                QuickPanel(model: model)
                seekCapsule
            }
        }
        // Allow an extra 160 points for the three playback buttons, padding and gap.
        .frame(maxWidth: transport == nil ? 760 : 920)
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
            #if os(visionOS)
            // Lit as the circle it is.
            .modifier(GazeHighlight(shape: Circle(), target: .round))
            .contentShape(Circle())
            #endif
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
