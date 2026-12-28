import Foundation
import Metal
import UIKit

/// What is played, how it is shown, and what is measured meanwhile.
@MainActor
final class ProbeModel: ObservableObject {
    @Published var files: [String] = []
    @Published var file: String?
    @Published var kind = ProjectionKind.flat
    @Published var layout = StereoLayout.mono
    @Published var isExtendedRange = false
    /// With HDR: Display P3's primaries for the textures and the layer, not BT.709's.
    @Published var isWide = false
    @Published var followsDevice = false
    @Published var isPaused = false
    /// The most pixels of a frame's texture, in millions; 0 for the frame's own size.
    @Published var megapixelLimit = 0
    @Published var status = ""

    private(set) var renderer: WindowRenderer?
    private var textures: FrameTextures?
    private var source: MPVSource?
    private var frameSize: (width: Int, height: Int)?
    private var timer: Timer?
    private var run = 0
    private var snapshots = 0
    /// Options for mpv given at launch, as `name=value,name=value`.
    private var extraOptions: [(String, String)] = []
    private var keepsVideoInBackground = false
    private var isRestartPending = false

    private var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    func attach(_ renderer: WindowRenderer) {
        guard self.renderer == nil else { return }
        self.renderer = renderer
        renderer.start()
        UIApplication.shared.isIdleTimerDisabled = true
        refreshFiles()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.report() }
        }
        // As the app does: no video while in the background. The system takes the
        // decoder's session away there, and mpv would go on decoding in software.
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.keepsVideoInBackground else { return }
                self.source?.run("set vid no")
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.source?.run("set vid auto") }
        }
        applyLaunchArguments()
    }

    func refreshFiles() {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: documents.path)) ?? []
        files = names.filter { ["mp4", "mkv", "mov", "webm", "m4v", "ts"].contains(($0 as NSString).pathExtension.lowercased()) }.sorted()
    }

    /// For runs started from the Mac: `-file name -kind … -layout … -hdr YES -spin 30
    /// -pauseAfter 8 -snapshotAfter 5 -megapixels 8 -probeAfter 5 -probeColumns 8 -probeRows 1 -wide YES -mpv name=value,name=value
    /// -keepVideoInBackground YES`.
    private func applyLaunchArguments() {
        let defaults = UserDefaults.standard
        isExtendedRange = defaults.bool(forKey: "hdr")
        isWide = defaults.bool(forKey: "wide")
        keepsVideoInBackground = defaults.bool(forKey: "keepVideoInBackground")
        extraOptions = (defaults.string(forKey: "mpv") ?? "").split(separator: ",").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
        }
        megapixelLimit = defaults.integer(forKey: "megapixels")
        renderer?.spin = defaults.float(forKey: "spin")
        guard let name = defaults.string(forKey: "file"), files.contains(name) else { return }
        play(name)
        if let word = defaults.string(forKey: "kind"), let kind = ProjectionKind(rawValue: word) { self.kind = kind }
        if let word = defaults.string(forKey: "layout"), let layout = StereoLayout(rawValue: word) { self.layout = layout }
        applyPresentation()
        let pause = defaults.double(forKey: "pauseAfter")
        if pause > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in self?.togglePause() }
        }
        let snapshot = defaults.double(forKey: "snapshotAfter")
        if snapshot > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + snapshot) { [weak self] in self?.snapshot() }
        }
        let probe = defaults.double(forKey: "probeAfter")
        if probe > 0 {
            let columns = max(defaults.integer(forKey: "probeColumns"), 1)
            let rows = max(defaults.integer(forKey: "probeRows"), 1)
            DispatchQueue.main.asyncAfter(deadline: .now() + probe) { [weak self] in
                self?.renderer?.probe(columns: columns, rows: rows)
            }
        }
    }

    /// Starts a file in a player of its own, once the last one is gone.
    func play(_ name: String) {
        guard let renderer else { return }
        file = name
        isPaused = false
        frameSize = nil
        run += 1
        let run = run
        let suggested = Presentation.suggested(forFileNamed: name)
        kind = ProjectionKind.allCases.first { Projection($0) == suggested.projection } ?? .flat
        layout = suggested.layout
        let isWide = isExtendedRange && isWide
        renderer.setExtendedRange(isExtendedRange, isWide: isWide)
        // The frame target says nothing of primaries and mpv takes BT.709; this names
        // them from outside. The hint is off so that the named ones are kept.
        let options = (isWide ? [("target-colorspace-hint", "no"), ("target-prim", "display-p3")] : []) + extraOptions
        renderer.textures = nil
        let old = source
        source = nil
        textures = nil
        let url = documents.appendingPathComponent(name).path
        let textures = FrameTextures(device: renderer.device, count: 2)
        Task.detached {
            old?.stop()
            let source = MPVSource(url: url, textures: textures, options: options) { width, height in
                Task { @MainActor [weak self] in self?.frameSized(width: width, height: height, run: run) }
            }
            await MainActor.run { [weak self] in
                guard let self, self.run == run, let source else {
                    // Not here: stopping waits for the player, and the player may wait
                    // for the main thread.
                    Task.detached { source?.stop() }
                    return
                }
                textures.retry = { [weak source] in source?.targetChanged() }
                self.textures = textures
                self.source = source
                renderer.textures = textures
                if self.frameSize != nil { self.applyPresentation() }
            }
        }
    }

    private func frameSized(width: Int, height: Int, run: Int) {
        // The parameters change for more than the size; the textures stay for those.
        guard run == self.run, frameSize?.width != width || frameSize?.height != height else { return }
        frameSize = (width, height)
        applyPresentation()
    }

    /// Makes the textures for the frame as it is to be shown, and tells mpv.
    func applyPresentation() {
        guard let renderer, let textures, let frameSize else { return }
        var presentation = Presentation()
        presentation.projection = Projection(kind)
        presentation.layout = layout
        let limit = megapixelLimit > 0 ? megapixelLimit * 1_000_000 : Int.max
        let geometry = PictureGeometry(
            frameWidth: frameSize.width, frameHeight: frameSize.height, presentation: presentation, maxPixels: limit
        )
        let headroom = Float(min(UIScreen.main.potentialEDRHeadroom, 8))
        let format = FrameTextures.Format(isExtendedRange: isExtendedRange, headroom: headroom)
        let made = textures.configure(width: geometry.targetWidth, height: geometry.targetHeight, format: format)
        print("MagicWindow: frame \(frameSize.width)×\(frameSize.height), textures \(textures.description), made \(made)")
        renderer.show(presentation, geometry: geometry)
        source?.targetChanged()
    }

    /// Starts the file again, once for all that asked in the same turn of the main thread.
    func restart() {
        guard !isRestartPending else { return }
        isRestartPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isRestartPending = false
            if let file = self.file { self.play(file) }
        }
    }

    func togglePause() {
        isPaused.toggle()
        source?.run("set pause \(isPaused ? "yes" : "no")")
    }

    func seek(_ seconds: Int) {
        source?.run("seek \(seconds)")
    }

    func setFollowsDevice(_ follows: Bool) {
        renderer?.setFollowsDevice(follows)
        followsDevice = renderer?.followsDevice ?? false
    }

    func resetView() {
        renderer?.yaw = 0
        renderer?.pitch = 0
        if followsDevice { setFollowsDevice(true) }
    }

    func centerHere() {
        renderer?.centerHere()
    }

    func snapshot() {
        snapshots += 1
        renderer?.snapshot(named: "snapshot-\(snapshots).png")
    }

    private func report() {
        guard let renderer else { return }
        let drawn = renderer.takeStats()
        let written = textures?.takeStats() ?? FrameTextures.Stats()
        let screen = UIScreen.main
        let lines = [
            String(format: "display %d/s, gpu %.1f ms, longest gap %.1f ms", drawn.drawn,
                   drawn.drawn > 0 ? drawn.gpuSeconds / Double(drawn.drawn) * 1000 : 0, drawn.longestInterval * 1000),
            String(format: "video %d/s, write %.1f ms, starved %d, failed %d", written.written,
                   written.written > 0 ? written.writeSeconds / Double(written.written) * 1000 : 0, written.starved, written.failed),
            textures?.description ?? "no textures",
            String(format: "memory %d MiB, left %d MiB, thermal %d, EDR %.2f of %.2f, brightness %.2f, low power %d",
                   Self.footprint() / 1_048_576, os_proc_available_memory() / 1_048_576,
                   ProcessInfo.processInfo.thermalState.rawValue, screen.currentEDRHeadroom, screen.potentialEDRHeadroom,
                   screen.brightness, ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0),
        ]
        let source = source
        // Off the main thread: reading a property waits for mpv's core.
        DispatchQueue.global().async {
            let all = lines + [source?.status() ?? ""]
            print("STATS " + all.joined(separator: " | "))
            DispatchQueue.main.async { [weak self] in self?.status = all.joined(separator: "\n") }
        }
    }

    private static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
