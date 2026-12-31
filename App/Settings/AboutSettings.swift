import SwiftUI

/// The app's version, where its source is, who made it, the licenses of what it is built
/// from, and the switch of the diagnostics. Everything is written here: the page asks
/// nothing of the network, and a link opens in the browser.
struct AboutSettings: View {
    @Binding var interface: YoruOptions

    var body: some View {
        SettingsForm(title: "About") {
            SettingsSection {
                LabeledContent("Version", value: Self.version)
                LabeledContent("Player Core", value: "mpv")
            }
            SettingsSection(header: "Project") {
                AboutLink(Project.repository) {
                    SettingLabel("Source Code", detail: "HankunYu/Yoru", symbol: "chevron.left.forwardslash.chevron.right")
                }
                AboutLink(Project.issues) {
                    SettingLabel("Report an Issue", detail: nil, symbol: "exclamationmark.bubble")
                }
                AboutLink(Project.privacyPolicy) {
                    SettingLabel("Privacy Policy", detail: nil, symbol: "lock.shield")
                }
            }
            SettingsSection(header: "Contributors") {
                ForEach(Project.contributors, id: \.self) { login in
                    AboutLink("https://github.com/\(login)") {
                        Text(verbatim: login)
                    }
                }
            }
            SettingsSection(header: "Licenses") {
                ForEach(Project.works, id: \.name) { work in
                    AboutLink(work.address) {
                        LabeledContent {
                            Text(verbatim: work.license)
                                .foregroundStyle(Color.secondary)
                        } label: {
                            Text(verbatim: work.name)
                        }
                    }
                }
            }
            SettingsSection {
                Toggle(isOn: $interface.diagnostics) {
                    SettingLabel(
                        "Diagnostics",
                        detail: "Adds an overlay to the player's menu showing the display and rendering state, for troubleshooting.",
                        symbol: "stethoscope"
                    )
                }
            }
        }
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "-"
        let build = info?["CFBundleVersion"] as? String ?? "-"
        return "\(version) (\(build))"
    }
}

/// What the About page says of the project.
private enum Project {
    static let repository = "https://github.com/HankunYu/Yoru"
    static let issues = repository + "/issues"
    static let privacyPolicy = repository + "/blob/main/PRIVACY.md"

    /// GitHub logins, in the order GitHub lists them. A merged pull request from someone
    /// new adds a line.
    static let contributors = ["HankunYu", "thoth42", "krzemin"]

    /// The app and what it is built from, with the license each has in this build: mpv
    /// and FFmpeg are their GPL builds.
    static let works: [(name: String, license: String, address: String)] = [
        ("YORU", "GPL-3.0-or-later", repository + "/blob/main/LICENSE"),
        ("mpv", "GPL-2.0-or-later", "https://mpv.io"),
        ("FFmpeg", "GPL-3.0-or-later", "https://ffmpeg.org"),
        ("libsmbclient", "GPL-3.0-or-later", "https://www.samba.org"),
        ("libsmb2", "LGPL-2.1-or-later", "https://github.com/sahlberg/libsmb2"),
        ("libass", "ISC", "https://github.com/libass/libass"),
        ("libplacebo", "LGPL-2.1-or-later", "https://code.videolan.org/videolan/libplacebo"),
        ("MoltenVK", "Apache-2.0", "https://github.com/KhronosGroup/MoltenVK"),
        ("LuaJIT", "MIT", "https://luajit.org"),
        ("Noto Sans CJK SC", "OFL-1.1", "https://github.com/notofonts/noto-cjk"),
    ]
}

/// A row that opens a page in the browser, marked as leaving the app.
private struct AboutLink<Label: View>: View {
    let address: String
    @ViewBuilder let label: Label

    init(_ address: String, @ViewBuilder label: () -> Label) {
        self.address = address
        self.label = label()
    }

    var body: some View {
        if let url = URL(string: address) {
            Link(destination: url) {
                HStack(spacing: 10) {
                    label
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            // A link gives its whole label the accent; a row's text is as on the other pages.
            .foregroundStyle(Color.primary)
        }
    }
}
