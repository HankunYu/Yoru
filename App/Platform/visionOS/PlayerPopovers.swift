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
        .buttonStyle(GazePlateStyle(cornerRadius: 14))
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
