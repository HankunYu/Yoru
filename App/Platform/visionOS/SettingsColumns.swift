import SwiftUI

/// Settings as the headset has them: the list of pages at the left and the page chosen
/// beside it, so that going from one to another is one pinch and nothing is pushed.
/// The list and the pages of options are the app's own controls. A page that edits a
/// list or a text (the shaders, a configuration file) is the system's form and editor.
struct SettingsColumns<Page: View>: View {
    @Binding var interface: YoruOptions
    /// Reads the files again: one may have been edited as text on another page.
    let reload: () -> Void
    @ViewBuilder let page: (SettingsCategory) -> Page

    @Environment(\.dismiss) private var dismiss
    @State private var destination = Destination.category(.playback)

    private enum Destination: Hashable {
        case category(SettingsCategory)
        case file(ConfigFile)
        case about
    }

    var body: some View {
        HStack(spacing: 0) {
            list
                .frame(width: 320)
            Divider()
            NavigationStack {
                shown
            }
            // Each page starts from its own root.
            .id(destination)
        }
        .frame(width: 1080, height: 740)
        .onChange(of: destination) { reload() }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Settings")
                    .font(.title.weight(.semibold))
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.1), in: .circle)
                }
                .buttonStyle(GazeButtonStyle())
                .accessibilityLabel(Text("Done"))
            }
            .padding(.leading, 28)
            .padding(.trailing, 20)
            .padding(.top, 24)
            .padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SettingsCategory.allCases) { category in
                        row(category.title, symbol: category.symbol, to: .category(category))
                    }
                    MenuHeading(title: "Configuration Files")
                        .padding(.top, 16)
                        .padding(.bottom, 2)
                    ForEach(ConfigFile.allCases) { file in
                        row(LocalizedStringKey(file.title), symbol: file.symbol, to: .file(file))
                    }
                    Divider()
                        .padding(.vertical, 10)
                        .padding(.horizontal, 14)
                    row("About", symbol: "info.circle", to: .about)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 20)
            }
        }
    }

    private func row(_ title: LocalizedStringKey, symbol: String, to target: Destination) -> some View {
        let isChosen = destination == target
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            destination = target
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 28)
                Text(title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .fontWeight(isChosen ? .bold : .regular)
            .padding(.horizontal, 14)
            .frame(minHeight: 56)
            // Chosen is a plate with a rim that stays, never a color.
            .background(.white.opacity(isChosen ? 0.18 : 0), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(isChosen ? 0.6 : 0), lineWidth: 1.5) }
        }
        .buttonStyle(GazePlateStyle(shape: shape, isChosen: isChosen))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    @ViewBuilder private var shown: some View {
        switch destination {
        case .category(let category):
            page(category)
        case .file(let file):
            ConfigFileEditor(file: file)
        case .about:
            SettingsPage(title: "About") {
                SettingsSection {
                    AboutRows(interface: $interface)
                }
            }
        }
    }
}

/// What the headset alone has to set: how the hands are used in the space, what is
/// about a flat picture there, and the formats chosen by hand for single videos.
struct SpaceSettingsSection: View {
    @Environment(PlaybackCoordinator.self) private var coordinator
    @State private var chosenFormats = PresentationStore.count()
    @State private var isConfirming = false

    var body: some View {
        @Bindable var coordinator = coordinator
        SettingsSection(header: "In the Space") {
            Toggle(isOn: $coordinator.usesHandPoses) {
                SettingLabel(
                    "Hand Gestures",
                    detail: "Hold up a fist to pause and an open hand to play.",
                    symbol: "hand.raised"
                )
            }
            Toggle(isOn: $coordinator.darkensSurroundings) {
                SettingLabel(
                    "Dark Surroundings",
                    detail: "Darken the room around a flat picture.",
                    symbol: "moon"
                )
            }
        }
        SettingsSection(
            footer: "A format set by hand on a video's Space page is remembered for that video. Restoring reads every video from its file again."
        ) {
            Button(role: .destructive) {
                isConfirming = true
            } label: {
                HStack {
                    SettingLabel("Restore Automatic Formats", detail: nil, symbol: "arrow.uturn.backward")
                    Spacer()
                    Text("\(chosenFormats)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            .disabled(chosenFormats == 0)
            .confirmationDialog(
                "Forget the format chosen for every video?",
                isPresented: $isConfirming,
                titleVisibility: .visible
            ) {
                Button("Restore Automatic Formats", role: .destructive) {
                    PresentationStore.forgetAll()
                    chosenFormats = PresentationStore.count()
                }
            }
        }
    }
}
