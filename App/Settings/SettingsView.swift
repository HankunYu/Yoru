import SwiftUI

/// Settings. Everything here is a view onto the files in the mpv config directory: the
/// options read and write single lines of `mpv.conf` and `script-opts/yoru.conf`, and the
/// same files can also be edited as text.
struct SettingsView: View {
    #if !os(visionOS)
    @Environment(\.dismiss) private var dismiss
    #endif
    @State private var player = PlayerOptions.load()
    @State private var interface = YoruOptions.load()

    var body: some View {
        root
            .onChange(of: player) { previous, current in current.save(changedFrom: previous) }
            .onChange(of: interface) { _, current in
                current.save()
                MediaPreviewStore.shared.rendersRemoteFiles = current.remoteThumbnails
            }
            // The files may have been edited as text in the meantime.
            .onAppear(perform: reload)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
    }

    #if os(visionOS)
    // The headset has the room for the pages beside their list.
    private var root: some View {
        SettingsColumns(interface: $interface, reload: reload) { category in
            page(for: category)
        }
    }
    #else
    private var root: some View {
        NavigationStack {
            SettingsForm(title: "Settings") {
                Section {
                    ForEach(SettingsCategory.allCases) { category in
                        NavigationLink {
                            page(for: category)
                        } label: {
                            SettingLabel(category.title, detail: category.summary, symbol: category.symbol)
                        }
                    }
                } footer: {
                    Text("Options are saved to the configuration files below and apply to the next video you open.")
                }
                configurationSection
                Section {
                    NavigationLink {
                        AboutSettings(interface: $interface)
                    } label: {
                        SettingLabel(
                            "About",
                            detail: "Version, source code, contributors, licenses and diagnostics.",
                            symbol: "info.circle"
                        )
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
    #endif

    private func reload() {
        // Compare first: assigning an equal value must not trigger a save.
        let loadedPlayer = PlayerOptions.load()
        if loadedPlayer != player { player = loadedPlayer }
        let loadedInterface = YoruOptions.load()
        if loadedInterface != interface { interface = loadedInterface }
    }

    @ViewBuilder
    private func page(for category: SettingsCategory) -> some View {
        switch category {
        case .playback: PlaybackSettings(player: $player, interface: $interface)
        case .video: VideoSettings(player: $player)
        case .audio: AudioSettings(player: $player)
        case .subtitles: SubtitleSettings(player: $player)
        case .gestures: GestureSettings(interface: $interface)
        case .shaders: ShaderSettings()
        case .storage: StorageSettings(player: $player, interface: $interface)
        }
    }

    #if !os(visionOS)
    private var configurationSection: some View {
        Section {
            ForEach(ConfigFile.allCases) { file in
                NavigationLink {
                    ConfigFileEditor(file: file)
                } label: {
                    SettingLabel(LocalizedStringKey(file.title), detail: file.summary, symbol: file.symbol)
                }
            }
        } header: {
            Text("Configuration Files")
        } footer: {
            Text("Edit the files directly for anything not listed above. They are the same files mpv uses on a desktop, and live in the mpv folder inside YORU in the Files app, next to fonts and scripts.")
        }
    }
    #endif
}

/// The pages Settings is divided into.
enum SettingsCategory: CaseIterable, Identifiable {
    case playback
    case video
    case audio
    case subtitles
    case gestures
    case shaders
    case storage

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .playback: "Playback"
        case .video: "Video"
        case .audio: "Audio"
        case .subtitles: "Subtitles"
        case .gestures:
            #if os(visionOS)
            "Space & Gestures"
            #else
            "Gestures"
            #endif
        case .shaders: "Shaders"
        case .storage: "Cache & Storage"
        }
    }

    var summary: LocalizedStringKey {
        switch self {
        case .playback: "Resuming, and what happens when a video ends."
        case .video: "Decoding, scaling and HDR."
        case .audio: "Preferred audio language."
        case .subtitles: "Language, size, position and font."
        case .gestures: "Double tap, brightness, volume and seeking."
        case .shaders: "Picture shaders, groups of them and color tables."
        case .storage: "Read-ahead buffer and thumbnails."
        }
    }

    var symbol: String {
        switch self {
        case .playback: "play.circle"
        case .video: "tv"
        case .audio: "waveform"
        case .subtitles: "captions.bubble"
        case .gestures: "hand.tap"
        case .shaders: "wand.and.stars"
        case .storage: "internaldrive"
        }
    }
}
