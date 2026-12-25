import SwiftUI

struct ControlsView: View {
    @Environment(ProbeModel.self) private var model
    @Environment(\.openImmersiveSpace) private var openImmersiveSpace
    @Environment(\.dismissImmersiveSpace) private var dismissImmersiveSpace
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Button(model.isSpaceOpen ? "Close Space" : "Open Space") {
                    Task {
                        model.wantsSpace = !model.isSpaceOpen
                        if model.isSpaceOpen {
                            await dismissImmersiveSpace()
                        } else {
                            await openImmersiveSpace(id: "probe")
                        }
                    }
                }
                Toggle("Full Immersion", isOn: Binding(
                    get: { model.immersion is FullImmersionStyle },
                    set: { model.immersion = $0 ? .full : .mixed }
                ))
            }
            Section("Picture") {
                Picker("Surface", selection: $model.surface) { options(Surface.self) }
                Picker("Layout", selection: $model.layout) { options(StereoLayout.self) }
                Picker("Packing", selection: $model.packing) { options(Packing.self) }
                Picker("Pattern", selection: $model.pattern) { options(Pattern.self) }
                Toggle("Swap Eyes", isOn: $model.swapsEyes)
                Toggle("Flip Vertically", isOn: $model.flipsVertically)
            }
            Section("Target") {
                Picker("Written by", selection: $model.writer) { options(Writer.self) }
                Picker("Format", selection: $model.format) { options(TargetFormat.self) }
                Picker("Size", selection: $model.size) { options(TargetSize.self) }
                Picker("Frames per Second", selection: $model.framesPerSecond) {
                    ForEach([24.0, 30, 60, 90, 120], id: \.self) { Text("\(Int($0))").tag($0) }
                }
                Toggle("Tone Mapping in Material", isOn: $model.tonemaps)
            }
            if model.writer == .mpv {
                Section("mpv") {
                    Picker("Video", selection: $model.videoURL) {
                        ForEach(ProbeModel.videos, id: \.url) { Text($0.name).tag($0.url) }
                    }
                    Picker("Longest Side", selection: $model.maxEdge) {
                        ForEach([2048, 4096, 8192], id: \.self) { Text("\($0)").tag($0) }
                    }
                    Picker("Headroom (RGBA16F)", selection: $model.headroom) {
                        ForEach([1.0, 2, 4], id: \.self) { Text(String(format: "%.0f ×", $0)).tag($0) }
                    }
                }
            }
            Section("Measured") {
                LabeledContent("State", value: model.status)
                LabeledContent("Presented", value: String(format: "%.1f / s", model.stats.presentedPerSecond))
                LabeledContent("Timeouts", value: String(format: "%.1f / s", model.stats.timeoutsPerSecond))
                LabeledContent("Wait for Drawable", value: String(format: "%.2f ms", model.stats.acquireMilliseconds))
                LabeledContent("Render and Finish", value: String(format: "%.2f ms", model.stats.renderMilliseconds))
                LabeledContent("Failed", value: String(format: "%.1f / s", model.stats.failuresPerSecond))
                if let writerStatus = model.stats.writerStatus {
                    Text(writerStatus).font(.caption)
                }
            }
        }
        .monospacedDigit()
        .onChange(of: scenePhase) { _, phase in
            // The system closes the space when the headset comes off. Coming back, it
            // is opened again if it was open before.
            guard phase == .active, model.wantsSpace, !model.isSpaceOpen else { return }
            Task { await openImmersiveSpace(id: "probe") }
        }
        .task {
            // For runs driven from the command line, where nobody presses the button.
            // "-writer libplacebo", "-format RGBA16F" and so on, from the argument domain.
            let defaults = UserDefaults.standard
            var settings: [String: String] = [:]
            for name in ["writer", "format", "size", "layout", "surface", "pattern", "url", "headroom", "fps", "tonemaps", "options", "position", "packing", "maxEdge"] {
                settings[name] = defaults.string(forKey: name)
            }
            if !settings.isEmpty { model.apply(settings) }
            Task { await model.watchControlFile() }
            // "-restartEvery 8" tears the source down and starts it again, over and over:
            // the check that stopping in the middle of playback leaves nothing behind.
            let restartEvery = defaults.double(forKey: "restartEvery")
            if restartEvery > 0 {
                Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(restartEvery))
                        model.restart()
                    }
                }
            }
            if ProcessInfo.processInfo.arguments.contains("-autoOpen") {
                model.wantsSpace = true
                await openImmersiveSpace(id: "probe")
            }
        }
    }

    private func options<Option: CaseIterable & Identifiable & RawRepresentable & Hashable>(
        _ type: Option.Type
    ) -> some View where Option.RawValue == String, Option.AllCases: RandomAccessCollection {
        ForEach(type.allCases) { Text($0.rawValue).tag($0) }
    }
}
