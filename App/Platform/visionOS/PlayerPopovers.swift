import SwiftUI

/// A button of the bar that opens a menu of the bar's own. The system's menu does not
/// tell when it is open, and the bar it hangs from leaves when nothing is done with it,
/// taking the menu along; a popover the bar presents itself is known to be open, and
/// holds the bar.
struct BarMenuButton<Label: View, Content: View>: View {
    @Binding var isPresented: Bool
    var width: CGFloat = 340
    @ViewBuilder let content: Content
    @ViewBuilder let label: Label

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            label
        }
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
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
        .buttonStyle(GazeRowStyle(cornerRadius: 14))
    }
}

/// The subtitle tracks and none, and the audio tracks where there is a choice.
struct TrackChoices: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        MenuHeading(title: "Subtitles")
        BarMenuRow(
            title: String(localized: "Off"), isChosen: !model.subtitleTracks.contains(where: \.isSelected)
        ) {
            model.select(nil, kind: .sub)
            close()
        }
        rows(model.subtitleTracks, kind: .sub)
        if model.audioTracks.count > 1 {
            Divider().padding(.vertical, 4)
            MenuHeading(title: "Audio")
            rows(model.audioTracks, kind: .audio)
        }
    }

    private func rows(_ tracks: [MediaTrack], kind: MediaTrack.Kind) -> some View {
        ForEach(tracks) { track in
            BarMenuRow(title: track.displayName, isChosen: track.isSelected) {
                model.select(track, kind: kind)
                close()
            }
        }
    }
}

/// The name of a group of rows.
struct MenuHeading: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.top, 4)
    }
}

/// How the frames are packed and where the picture is shown: the settings panel's page
/// for what only the headset has.
struct PictureChoices: View {
    @Environment(PlaybackCoordinator.self) private var coordinator

    var body: some View {
        let presentation = coordinator.presentation
        MenuHeading(title: "Projection")
        ForEach(ProjectionKind.allCases) { kind in
            BarMenuRow(title: Self.title(of: kind), isChosen: presentation.projection.kind == kind) {
                update { $0.projection = Projection(kind) }
            }
        }
        // What only the chosen projection has.
        switch presentation.projection {
        case .fisheye(let fieldOfView):
            MenuHeading(title: "Field of View")
            ForEach(Self.fields(with: fieldOfView), id: \.self) { field in
                BarMenuRow(title: "\(field.formatted())°", isChosen: field == fieldOfView) {
                    update { $0.projection = .fisheye(fieldOfView: field) }
                }
            }
        case .cubemap(let faces, let inset) where faces != .equiAngular:
            BarMenuRow(title: String(localized: "Top and Bottom Faces Turned"), isChosen: faces == .turned) {
                update { $0.projection = .cubemap(faces == .turned ? .standard : .turned, inset: inset) }
            }
        default:
            EmptyView()
        }
        if let undrawn = coordinator.undrawnProjection {
            Text("This file says its projection is “\(undrawn)”, which Yoru cannot show yet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
        }
        Divider().padding(.vertical, 4)
        MenuHeading(title: "Stereo Layout")
        choice(String(localized: "Mono (2D)"), \.layout, .mono)
        choice(String(localized: "Side by Side (SBS)"), \.layout, .sideBySide)
        choice(String(localized: "Top-Bottom (TB)"), \.layout, .overUnder)
        if presentation.layout != .mono {
            // Each eye squeezed along the split to fit an ordinary frame.
            BarMenuRow(
                title: presentation.layout == .sideBySide ? String(localized: "Half Width") : String(localized: "Half Height"),
                isChosen: presentation.packing == .half
            ) {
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
            BarMenuRow(title: String(localized: "Recenter in \(PlaybackCoordinator.recenterDelay) Seconds"), symbol: "scope") {
                coordinator.recenterSoon()
            }
            BarMenuRow(title: String(localized: "Level Picture"), symbol: "arrow.up.and.down") {
                coordinator.stage.level()
            }
        }
    }

    private static func title(of kind: ProjectionKind) -> String {
        switch kind {
        case .flat: String(localized: "Flat")
        case .equirectangular180: String(localized: "180° Equirectangular")
        case .equirectangular360: String(localized: "360° Equirectangular")
        case .fisheye: String(localized: "Fisheye")
        case .cubemap: String(localized: "360° Cubemap")
        case .equiAngularCubemap: String(localized: "360° Equi-Angular Cubemap (EAC)")
        }
    }

    /// The fields of view on offer, with the file's own among them.
    private static func fields(with current: Double) -> [Double] {
        (Projection.fisheyeFields + [current]).sorted().reduce(into: []) { if $0.last != $1 { $0.append($1) } }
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
