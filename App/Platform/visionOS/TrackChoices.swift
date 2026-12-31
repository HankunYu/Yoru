import SwiftUI

/// The subtitle tracks and none, and the audio tracks where there is a choice: the
/// system's list in a popover of the bar. Not the system's menu, which does not tell
/// when it is open: the bar it hangs from leaves when nothing is done with it and would
/// take the menu along. A popover the bar presents itself holds the bar.
struct TrackChoices: View {
    let model: PlayerModel
    let close: () -> Void

    var body: some View {
        List {
            Section("Subtitles") {
                row(String(localized: "Off"), isChosen: !model.subtitleTracks.contains(where: \.isSelected)) {
                    model.select(nil, kind: .sub)
                }
                rows(model.subtitleTracks, kind: .sub)
            }
            if model.audioTracks.count > 1 {
                Section("Audio") { rows(model.audioTracks, kind: .audio) }
            }
        }
        .contentMargins(.top, 20, for: .scrollContent)
        .scrollBounceBehavior(.basedOnSize)
        .sidePanelScrollFade()
        .frame(width: 400, height: min(height, 520))
    }

    /// About that of the rows: the list takes whatever height it is given, and tells
    /// that of its content only once it has one.
    private var height: CGFloat {
        let audioCount = model.audioTracks.count > 1 ? model.audioTracks.count : 0
        let sections = audioCount > 0 ? 2 : 1
        return CGFloat(1 + model.subtitleTracks.count + audioCount) * 64 + CGFloat(sections) * 64 + 44
    }

    private func rows(_ tracks: [MediaTrack], kind: MediaTrack.Kind) -> some View {
        ForEach(tracks) { track in
            row(track.displayName, isChosen: track.isSelected) { model.select(track, kind: kind) }
        }
    }

    private func row(_ title: String, isChosen: Bool, choose: @escaping () -> Void) -> some View {
        Button {
            choose()
            close()
        } label: {
            HStack(spacing: 12) {
                Text(title)
                    .lineLimit(2)
                Spacer(minLength: 12)
                Image(systemName: "checkmark")
                    .fontWeight(.semibold)
                    .opacity(isChosen ? 1 : 0)
            }
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
