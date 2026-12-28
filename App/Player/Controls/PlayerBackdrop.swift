import SwiftUI

/// Non-interactive layer over the video: scrims behind the controls, the OSD pill,
/// the buffering indicator and the optional diagnostics panel.
struct PlayerBackdrop: View {
    let model: PlayerModel
    /// Extra diagnostic lines owned by the view controller (layer, screen, posture).
    let environmentLines: () -> [String]
    /// Whether the picture is darkened behind controls lying over it.
    var darkensBehindControls = true

    var body: some View {
        ZStack {
            // The scrims keep floating controls legible; controls with their own area
            // leave the picture untouched.
            scrims
                .opacity(showsScrims ? 1 : 0)
                .animation(.easeInOut(duration: 0.25), value: showsScrims)

            if model.isWaiting {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.large)
                        .tint(.white)
                    // How fast the source is delivering, so a stall can be told from a slow
                    // link. Local files open without reading through a measured stream.
                    if model.showsTransferSpeed {
                        Text(verbatim: "\(Int64(model.transferSpeed).formatted(.byteCount(style: .binary)))/s")
                            .font(.footnote.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .shadow(color: Theme.controlShadow, radius: 6, y: 1)
                    }
                }
            }

            VStack(spacing: 12) {
                if let osd = model.osd {
                    OSDPill(message: osd)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
                if model.showsDiagnostics {
                    PlayerDiagnostics(model: model, environmentLines: environmentLines)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 64)
            .padding(.horizontal, 16)
            .animation(.snappy(duration: 0.2), value: model.osd != nil)
        }
        .ignoresSafeArea()
    }

    private var showsScrims: Bool {
        darkensBehindControls && model.controlsVisible && !model.hasDedicatedControlArea && !model.showsAdjustments
    }

    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 140)
            Spacer(minLength: 0)
            LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                .frame(height: 160)
        }
    }
}

/// mpv's properties and Yoru's own readings, for looking into a playback problem.
struct PlayerDiagnostics: View {
    let model: PlayerModel
    let environmentLines: () -> [String]

    var body: some View {
        let lines = PlayerModel.shownDiagnostics.map { "\($0): \(model.property($0) ?? "-")" }
            + model.streamDiagnostics + environmentLines()
        Text(lines.joined(separator: "\n"))
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.white)
            .padding(10)
            .background(.black.opacity(0.55), in: .rect(cornerRadius: 10))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Transient feedback for gestures and property changes.
private struct OSDPill: View {
    let message: OSDMessage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: message.symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 22)
            if let level = message.level {
                Capsule()
                    .fill(.white.opacity(0.25))
                    .frame(width: 96, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(.white)
                            .frame(width: 96 * min(max(level, 0), 1), height: 4)
                    }
            }
            Text(message.text)
                .font(.subheadline.weight(.semibold).monospacedDigit())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .surface(in: .capsule)
    }
}

/// The subtitles as the app shows them itself, where mpv would draw them bent onto a
/// surface (`PlayerModel.hostsSubtitles`): plain text at the foot of the picture, the
/// second subtitle at its head. Their own styling and pictures are not shown.
struct HostedSubtitles: View {
    let model: PlayerModel

    var body: some View {
        if model.hostsSubtitles, model.flag(.subtitlesVisible) {
            VStack {
                line(model.secondarySubtitleText)
                Spacer(minLength: 0)
                line(model.subtitleText)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func line(_ text: String) -> some View {
        if !text.isEmpty {
            Text(verbatim: text)
                .font(.system(size: 20 * model.number(.subtitleScale), weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .shadow(color: .black, radius: 1.5)
                .shadow(color: .black.opacity(0.8), radius: 3, y: 1)
        }
    }
}
