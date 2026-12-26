import SwiftUI

/// The menus of the player's bar on visionOS. The system's menu does not tell when it
/// is open, and the bar it hangs from leaves when nothing is done with it, taking the
/// menu along; a popover the bar presents itself is known to be open, and holds the bar.
enum BarMenu: Hashable {
    case picture, subtitles, audio, speed, more
}

/// A button of the bar that opens one of its menus, one at a time.
struct BarMenuButton<Label: View, Content: View>: View {
    let menu: BarMenu
    @Binding var active: BarMenu?
    var width: CGFloat = 320
    @ViewBuilder let content: Content
    @ViewBuilder let label: Label

    var body: some View {
        Button {
            active = active == menu ? nil : menu
        } label: {
            label
        }
        .popover(
            isPresented: Binding(
                get: { active == menu },
                // Closed by the system, on a pinch beside it; another may be open by now.
                set: { isPresented in if !isPresented, active == menu { active = nil } }
            ),
            arrowEdge: .bottom
        ) {
            ScrollView {
                VStack(spacing: 4) { content }
                    .padding(12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: width)
            .frame(maxHeight: 460)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One thing to choose or do in a menu.
struct BarMenuRow: View {
    let title: String
    var symbol: String?
    /// Marked as the one chosen, or as on.
    var isChosen = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let symbol {
                    Image(systemName: symbol)
                        .frame(width: 24)
                }
                Text(title)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 12)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .opacity(isChosen ? 1 : 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 48)
        }
        .buttonStyle(BarMenuRowStyle())
    }
}

private struct BarMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        configuration.label
            .modifier(GazeHighlight(shape: shape, scale: 1.02, followsGaze: true, pace: 0.7))
            .contentShape(shape)
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// The subtitle tracks, and none.
struct SubtitleChoices: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        BarMenuRow(
            title: String(localized: "Off"), isChosen: !model.subtitleTracks.contains(where: \.isSelected)
        ) {
            model.select(nil, kind: .sub)
            close()
        }
        TrackChoices(model: model, tracks: model.subtitleTracks, kind: .sub, close: close)
    }
}

struct TrackChoices: View {
    let model: PlayerModel
    let tracks: [MediaTrack]
    let kind: MediaTrack.Kind
    let close: () -> Void

    var body: some View {
        ForEach(tracks) { track in
            BarMenuRow(title: track.displayName, isChosen: track.isSelected) {
                model.select(track, kind: kind)
                close()
            }
        }
    }
}

struct SpeedChoices: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        ForEach(PlayerModel.speeds, id: \.self) { speed in
            BarMenuRow(title: PlayerModel.format(speed: speed), isChosen: abs(model.speed - speed) < 0.001) {
                model.setSpeed(speed)
                close()
            }
        }
    }
}

/// What is asked for less often: the file's facts, and what is drawn over the picture.
struct MoreChoices: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        BarMenuRow(title: String(localized: "File Info"), symbol: "info.circle") {
            close()
            model.showInfo()
        }
        // These stay open: they are switches, and may be wanted together.
        BarMenuRow(title: String(localized: "Statistics"), symbol: "chart.bar.xaxis", isChosen: model.showsStats) {
            model.toggleStats()
        }
        if model.offersDiagnostics {
            BarMenuRow(title: String(localized: "Diagnostics"), symbol: "stethoscope", isChosen: model.showsDiagnostics) {
                model.showsDiagnostics.toggle()
            }
        }
    }
}

/// How the frames are packed and where the picture is shown.
struct PictureChoices: View {
    let coordinator: PlaybackCoordinator

    var body: some View {
        let presentation = coordinator.presentation
        heading("Projection")
        choice(String(localized: "Flat"), \.projection, .flat)
        choice("180°", \.projection, .dome180)
        choice("360°", \.projection, .sphere360)
        Divider().padding(.vertical, 4)
        heading("Picture")
        choice("2D", \.layout, .mono)
        choice(String(localized: "Side by Side"), \.layout, .sideBySide)
        choice(String(localized: "Top and Bottom"), \.layout, .overUnder)
        if presentation.layout != .mono {
            BarMenuRow(title: String(localized: "Half Width or Height"), isChosen: presentation.packing == .half) {
                update { $0.packing = $0.packing == .half ? .full : .half }
            }
            BarMenuRow(title: String(localized: "Swap Eyes"), isChosen: presentation.swapsEyes) {
                update { $0.swapsEyes.toggle() }
            }
        }
        Divider().padding(.vertical, 4)
        if !presentation.isImmersive {
            BarMenuRow(title: String(localized: "Show Around Me"), symbol: "visionpro", isChosen: coordinator.place == .space) {
                coordinator.setPlace(coordinator.place == .space ? .window : .space)
            }
        }
        if coordinator.place == .space {
            if !presentation.isImmersive {
                BarMenuRow(
                    title: String(localized: "Dark Surroundings"), symbol: "moon", isChosen: coordinator.darkensSurroundings
                ) {
                    coordinator.darkensSurroundings.toggle()
                }
            }
            BarMenuRow(title: String(localized: "Hand Gestures"), symbol: "hand.raised", isChosen: coordinator.usesHandPoses) {
                coordinator.usesHandPoses.toggle()
            }
            BarMenuRow(title: String(localized: "Recenter"), symbol: "scope") {
                coordinator.stage.recenter()
            }
        }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 4)
    }

    private func choice<Value: Equatable>(
        _ title: String, _ keyPath: WritableKeyPath<Presentation, Value>, _ value: Value
    ) -> some View {
        BarMenuRow(title: title, isChosen: coordinator.presentation[keyPath: keyPath] == value) {
            update { $0[keyPath: keyPath] = value }
        }
    }

    private func update(_ change: (inout Presentation) -> Void) {
        var presentation = coordinator.presentation
        change(&presentation)
        coordinator.setPresentation(presentation)
    }
}
