import SwiftUI

// One page per settings category. Each edits a binding owned by `SettingsView`, which
// saves on change.

struct PlaybackSettings: View {
    @Binding var player: PlayerOptions
    @Binding var interface: YoruOptions
    @State private var resumePositionCount = ConfigDirectory.resumePositionCount
    @State private var isConfirmingClear = false

    var body: some View {
        SettingsPage(title: "Playback") {
            SettingsSection {
                Toggle(isOn: $player.resumesPlayback) {
                    SettingLabel(
                        "Resume Playback",
                        detail: "Continue each video where you left off.",
                        symbol: "arrow.clockwise"
                    )
                }
                Button(role: .destructive) {
                    isConfirmingClear = true
                } label: {
                    HStack {
                        SettingLabel("Clear Resume Positions", detail: nil, symbol: "clock.arrow.circlepath")
                        Spacer()
                        Text("\(resumePositionCount)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .disabled(resumePositionCount == 0)
                .confirmationDialog(
                    "Forget where every video was left off?",
                    isPresented: $isConfirmingClear,
                    titleVisibility: .visible
                ) {
                    Button("Clear Resume Positions", role: .destructive) {
                        ConfigDirectory.clearResumePositions()
                        resumePositionCount = ConfigDirectory.resumePositionCount
                    }
                }
            }
            SettingsSection {
                #if os(iOS)
                // The headset's bar has its one place for them.
                SettingChoice(
                    "Playback Controls", symbol: "playpause",
                    options: [
                        (PlaybackControlsLayout.centered, String(localized: "Centered")),
                        (.bottom, String(localized: "Bottom Bar")),
                    ],
                    selection: $interface.controlsLayout
                )
                #endif
                SettingChoice(
                    "Skip Interval", symbol: "goforward",
                    options: SkipInterval.allCases.map { ($0, String(localized: "\($0.rawValue) Seconds")) },
                    selection: $interface.skipInterval
                )
                SettingChoice(
                    "When a Video Ends", symbol: "stop.circle",
                    options: [
                        (EndAction.next, String(localized: "Play Next")),
                        (.stay, String(localized: "Stay on Last Frame")),
                        (.close, String(localized: "Close Player")),
                    ],
                    selection: $interface.endAction
                )
            }
            #if os(visionOS)
            // On iOS this is with the touch gestures, which the headset has few of.
            SettingsSection {
                FastSeekBarToggle(isOn: $interface.seekbarKeyframes)
            }
            #endif
        }
    }
}

private struct FastSeekBarToggle: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            SettingLabel(
                "Fast Seek Bar",
                detail: "Jump between keyframes while dragging; land exactly on release.",
                symbol: "forward.frame"
            )
        }
    }
}

struct VideoSettings: View {
    @Binding var player: PlayerOptions

    var body: some View {
        SettingsPage(title: "Video") {
            SettingsSection {
                Toggle(isOn: $player.usesHardwareDecoding) {
                    SettingLabel(
                        "Hardware Decoding",
                        detail: "Decode with the device's video hardware. Turn off only to troubleshoot.",
                        symbol: "cpu"
                    )
                }
                Toggle(isOn: $player.usesHighQualityScaling) {
                    SettingLabel(
                        "High Quality Scaling",
                        detail: "Sharper scaling filters. Uses more power.",
                        symbol: "sparkles"
                    )
                }
                Toggle(isOn: $player.debands) {
                    SettingLabel(
                        "Debanding",
                        detail: "Smooth out color bands in gradients and dark scenes. Uses more power.",
                        symbol: "circle.lefthalf.filled"
                    )
                }
            }
            SettingsSection {
                Toggle(isOn: $player.outputsHDR) {
                    SettingLabel(
                        "HDR Output",
                        detail: "Show HDR video as HDR. Turn off to convert it to standard range.",
                        symbol: "sun.max"
                    )
                }
            }
        }
    }
}

struct AudioSettings: View {
    @Binding var player: PlayerOptions

    var body: some View {
        SettingsPage(title: "Audio") {
            SettingsSection(footer: "Which track to pick when a video has several.") {
                LanguagePicker("Audio Language", symbol: "waveform", selection: $player.audioLanguage)
            }
        }
    }
}

struct SubtitleSettings: View {
    @Binding var player: PlayerOptions
    @State private var fontFamilies = FontLibrary.families()

    var body: some View {
        SettingsPage(title: "Subtitles") {
            SettingsSection {
                LanguagePicker("Subtitle Language", symbol: "captions.bubble", selection: $player.subtitleLanguage)
                Toggle(isOn: $player.loadsExternalSubtitles) {
                    SettingLabel(
                        "Load External Subtitles",
                        detail: "Use subtitle files next to the video with a matching name.",
                        symbol: "doc.badge.plus"
                    )
                }
            }
            SettingsSection(footer: "100 puts subtitles at the bottom; lower values move them up. Fonts come from the fonts folder inside the mpv folder. Subtitles with their own styling may ignore the font and position.") {
                SettingSlider(
                    title: "Subtitle Size",
                    symbol: "textformat.size",
                    valueText: player.subtitleScale.formatted(.percent.precision(.fractionLength(0))),
                    value: $player.subtitleScale,
                    range: 0.5...2,
                    step: 0.05
                )
                SettingSlider(
                    title: "Vertical Position",
                    symbol: "arrow.up.and.down",
                    valueText: "\(player.subtitlePosition)",
                    value: Binding(
                        get: { Double(player.subtitlePosition) },
                        set: { player.subtitlePosition = Int($0.rounded()) }
                    ),
                    range: 60...100,
                    step: 1
                )
                SettingChoice(
                    "Font", symbol: "textformat",
                    options: [(String?.none, String(localized: "Default"))] + fontOptions.map { (String?.some($0), $0) },
                    selection: $player.subtitleFont
                )
            }
        }
    }

    /// The installed families other than the default, plus the current value if its font
    /// file is gone, so the picker can still show it.
    private var fontOptions: [String] {
        var families = fontFamilies.filter { $0 != FontLibrary.defaultFamily }
        if let current = player.subtitleFont, !families.contains(current) {
            families.append(current)
        }
        return families
    }
}

struct GestureSettings: View {
    @Binding var interface: YoruOptions

    private static let seekSteps = [5, 10, 15, 30]
    private static let holdSpeeds = [1.5, 2, 2.5, 3, 4]

    #if os(visionOS)
    private static let title: LocalizedStringKey = "Space & Gestures"
    #else
    private static let title: LocalizedStringKey = "Gestures"
    #endif

    var body: some View {
        SettingsPage(title: Self.title) {
            #if os(visionOS)
            SpaceSettingsSection()
            #endif
            SettingsSection(footer: "A double tap in the middle always plays or pauses.") {
                SettingChoice(
                    "Double Tap Sides", symbol: "hand.tap",
                    options: [(0, String(localized: "Play / Pause"))]
                        + doubleTapOptions.map { ($0, String(localized: "Seek \($0) s")) },
                    selection: $interface.doubleTapSeek
                )
                SettingChoice(
                    "Hold to Speed Up", symbol: "forward",
                    options: holdSpeedOptions.map { ($0, String(format: "%g×", $0)) },
                    selection: $interface.holdSpeed
                )
            }
            #if !os(visionOS)
            // The headset has no brightness of its own to set, and its volume is the crown's.
            SettingsSection {
                Toggle(isOn: $interface.brightnessGesture) {
                    SettingLabel(
                        "Brightness",
                        detail: "Drag up or down on one half of the video.",
                        symbol: "sun.max"
                    )
                }
                Toggle(isOn: $interface.volumeGesture) {
                    SettingLabel(
                        "Volume",
                        detail: "Drag up or down on the other half.",
                        symbol: "speaker.wave.2"
                    )
                }
                SettingChoice(
                    "Sides", symbol: "rectangle.split.2x1",
                    options: [
                        (false, String(localized: "Brightness Left, Volume Right")),
                        (true, String(localized: "Volume Left, Brightness Right")),
                    ],
                    selection: $interface.swapsGestureSides
                )
            }
            #endif
            SettingsSection(footer: "Bindings written in input.conf take precedence over the gestures on this page.") {
                #if !os(visionOS)
                FastSeekBarToggle(isOn: $interface.seekbarKeyframes)
                #endif
                SettingSlider(
                    title: "Swipe Sensitivity",
                    symbol: "hand.draw",
                    valueText: String(format: "%.2f s / pt", interface.swipeSeekRate),
                    value: $interface.swipeSeekRate,
                    range: 0.03...0.4,
                    step: 0.01
                )
            }
        }
    }

    // A value written by hand in the file is offered too, so the picker can show it.
    private var doubleTapOptions: [Int] {
        (Self.seekSteps + [interface.doubleTapSeek]).filter { $0 > 0 }.uniqueSorted()
    }

    private var holdSpeedOptions: [Double] {
        (Self.holdSpeeds + [interface.holdSpeed]).uniqueSorted()
    }
}

struct StorageSettings: View {
    @Binding var player: PlayerOptions
    @Binding var interface: YoruOptions
    @State private var thumbnailBytes = MediaPreviewStore.shared.diskUsage()

    private static let bufferSizes = [64, 300, 500]

    var body: some View {
        SettingsPage(title: "Cache & Storage") {
            SettingsSection(footer: "How much of a video is loaded ahead of playback. A larger buffer rides out slow moments on network files and uses more memory.") {
                SettingChoice(
                    "Read-Ahead Buffer", symbol: "arrow.down.to.line",
                    options: [(Int?.none, String(localized: "Default"))] + bufferOptions.map { (Int?.some($0), "\($0) MB") },
                    selection: $player.readAheadMegabytes
                )
            }
            SettingsSection(footer: "Thumbnails are made again the next time a video is shown.") {
                Toggle(isOn: $interface.remoteThumbnails) {
                    SettingLabel(
                        "Thumbnails for Server Files",
                        detail: "Reads a few megabytes of each video once to make its thumbnail.",
                        symbol: "photo.badge.arrow.down"
                    )
                }
                Button(role: .destructive) {
                    MediaPreviewStore.shared.clear()
                    thumbnailBytes = MediaPreviewStore.shared.diskUsage()
                } label: {
                    HStack {
                        SettingLabel("Clear Thumbnails", detail: nil, symbol: "photo.on.rectangle")
                        Spacer()
                        Text(thumbnailBytes, format: .byteCount(style: .file))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .disabled(thumbnailBytes == 0)
            }
        }
    }

    private var bufferOptions: [Int] {
        (Self.bufferSizes + [player.readAheadMegabytes].compactMap { $0 }).uniqueSorted()
    }
}

private extension Array where Element: Hashable & Comparable {
    func uniqueSorted() -> [Element] {
        Set(self).sorted()
    }
}
