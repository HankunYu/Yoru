import SwiftUI

/// Picks a track language; a hand-written list in the file shows up as an extra entry.
struct LanguagePicker: View {
    let title: LocalizedStringKey
    let symbol: String
    @Binding var selection: LanguagePreference

    init(_ title: LocalizedStringKey, symbol: String, selection: Binding<LanguagePreference>) {
        self.title = title
        self.symbol = symbol
        _selection = selection
    }

    var body: some View {
        SettingChoice(title, symbol: symbol, options: options.map { ($0, name(of: $0)) }, selection: $selection)
    }

    private var options: [LanguagePreference] {
        if case .custom = selection {
            return LanguagePreference.presets + [selection]
        }
        return LanguagePreference.presets
    }

    private func name(of option: LanguagePreference) -> String {
        switch option {
        case .automatic: String(localized: "Automatic")
        case .chinese: String(localized: "Chinese")
        case .english: String(localized: "English")
        case .japanese: String(localized: "Japanese")
        case .korean: String(localized: "Korean")
        case .custom(let codes): codes
        }
    }
}

/// A settings row label: icon, title and an optional one-line explanation.
struct SettingLabel: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey?
    let symbol: String

    init(_ title: LocalizedStringKey, detail: LocalizedStringKey?, symbol: String) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .foregroundStyle(.primary)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A labelled slider row with its current value shown at the trailing edge.
struct SettingSlider: View {
    let title: LocalizedStringKey
    let symbol: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SettingLabel(title, detail: nil, symbol: symbol)
                Spacer()
                Text(valueText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: step)
        }
        .padding(.vertical, 4)
    }
}

/// A settings page: the system's form, on iOS over the app's dark ground.
struct SettingsForm<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        Form {
            #if os(visionOS)
            content
            #else
            content
                .listRowBackground(Theme.card)
            #endif
        }
        .settingsBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    /// What a settings page stands on: on iOS the app's dark ground, on the headset the
    /// window's glass as the system has it.
    @ViewBuilder
    func settingsBackground() -> some View {
        #if os(visionOS)
        self
        #else
        scrollContentBackground(.hidden)
            .background(Theme.background)
        #endif
    }
}

/// One of a few values.
struct SettingChoice<Value: Hashable>: View {
    let title: LocalizedStringKey
    let symbol: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    init(_ title: LocalizedStringKey, symbol: String, options: [(Value, String)], selection: Binding<Value>) {
        self.title = title
        self.symbol = symbol
        self.options = options.map { (value: $0.0, title: $0.1) }
        _selection = selection
    }

    var body: some View {
        Picker(selection: $selection) {
            ForEach(options, id: \.value) { option in
                Text(option.title).tag(option.value)
            }
        } label: {
            SettingLabel(title, detail: nil, symbol: symbol)
        }
    }
}

/// A group of rows of a settings page, with what is said over and under it.
struct SettingsSection<Content: View>: View {
    var header: LocalizedStringKey?
    var footer: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        // A section given no header is not one given an empty header: the form
        // leaves room for the second.
        switch (header, footer) {
        case (nil, nil): Section { content }
        case (let header?, nil): Section { content } header: { Text(header) }
        case (nil, let footer?): Section { content } footer: { Text(footer) }
        case (let header?, let footer?): Section { content } header: { Text(header) } footer: { Text(footer) }
        }
    }
}

/// The app's version, its core, and the switch of the diagnostics.
struct AboutRows: View {
    @Binding var interface: YoruOptions

    var body: some View {
        LabeledContent("Version", value: Self.version)
        LabeledContent("Player Core", value: "mpv")
        Toggle(isOn: $interface.diagnostics) {
            SettingLabel(
                "Diagnostics",
                detail: "Adds an overlay to the player's menu showing the display and rendering state, for troubleshooting.",
                symbol: "stethoscope"
            )
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(version) (\(build))"
    }
}
