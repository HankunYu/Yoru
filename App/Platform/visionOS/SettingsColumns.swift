import SwiftUI

/// Settings as the headset has them: the list of pages at the left and the page chosen
/// beside it, so that going from one to another is one pinch and nothing is pushed.
/// All of it is the system's: the split view, the list, the forms and their controls.
struct SettingsColumns<Page: View>: View {
    @Binding var interface: YoruOptions
    /// Reads the files again: one may have been edited as text on another page.
    let reload: () -> Void
    @ViewBuilder let page: (SettingsCategory) -> Page

    @Environment(\.dismiss) private var dismiss
    @State private var destination: Destination? = .category(.playback)

    private enum Destination: Hashable {
        case category(SettingsCategory)
        case file(ConfigFile)
        case about
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $destination) {
                Section {
                    ForEach(SettingsCategory.allCases) { category in
                        Label(category.title, systemImage: category.symbol)
                            .tag(Destination.category(category))
                    }
                }
                Section("Configuration Files") {
                    ForEach(ConfigFile.allCases) { file in
                        Label(file.title, systemImage: file.symbol)
                            .tag(Destination.file(file))
                    }
                }
                Section {
                    Label("About", systemImage: "info.circle")
                        .tag(Destination.about)
                }
            }
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(320)
            .toolbar(removing: .sidebarToggle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        } detail: {
            NavigationStack {
                shown
            }
            // Each page starts from its own root.
            .id(destination)
        }
        .frame(width: 1080, height: 740)
        .onChange(of: destination) { reload() }
    }

    @ViewBuilder private var shown: some View {
        switch destination {
        case .category(let category):
            page(category)
        case .file(let file):
            ConfigFileEditor(file: file)
        case .about:
            SettingsForm(title: "About") {
                SettingsSection {
                    AboutRows(interface: $interface)
                }
            }
        case nil:
            EmptyView()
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
            .alert("Forget the format chosen for every video?", isPresented: $isConfirming) {
                Button("Restore Automatic Formats", role: .destructive) {
                    PresentationStore.forgetAll()
                    chosenFormats = PresentationStore.count()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
}
