import ARKit
import Libmpv
import CoreGraphics
import Metal
import Observation
import os
import QuartzCore
import RealityKit
import SwiftUI

enum Surface: String, CaseIterable, Identifiable {
    case screen = "Screen", dome180 = "180°", sphere360 = "360°"
    var id: Self { self }
}

enum StereoLayout: String, CaseIterable, Identifiable {
    case mono = "Mono", sideBySide = "Side by side", overUnder = "Over-under"
    var id: Self { self }
}

enum Pattern: String, CaseIterable, Identifiable {
    case eyes = "Eyes and grid", ramp = "Gray ramp", luminance = "Luminance blocks"
    var id: Self { self }
}

enum Writer: String, CaseIterable, Identifiable {
    case metal = "Metal", placebo = "libplacebo", mpv = "mpv"
    var id: Self { self }
}

enum TargetFormat: String, CaseIterable, Identifiable {
    case bgra8 = "BGRA8", bgra8sRGB = "BGRA8 sRGB", rgba16Float = "RGBA16F", rgb10a2 = "RGB10A2", bgr10xr = "BGR10 XR"
    var id: Self { self }

    /// The libplacebo format of the same layout. It has no sRGB formats: an sRGB drawable
    /// is imported as plain BGRA8, which is itself something to find out about.
    var placeboName: String? {
        switch self {
        case .bgra8, .bgra8sRGB: "bgra8"
        case .rgba16Float: "rgba16hf"
        case .rgb10a2: "rgb10a2"
        case .bgr10xr: nil
        }
    }

    var pixelFormat: MTLPixelFormat {
        switch self {
        case .bgra8: .bgra8Unorm
        case .bgra8sRGB: .bgra8Unorm_srgb
        case .rgba16Float: .rgba16Float
        case .rgb10a2: .rgb10a2Unorm
        case .bgr10xr: .bgr10_xr
        }
    }
}

enum TargetSize: String, CaseIterable, Identifiable {
    case hd = "1920 × 1080", uhd = "3840 × 2160", vr6k = "5760 × 2880", vr8k = "7680 × 3840", uhd8k = "7680 × 4320", vr8kWide = "8192 × 4096", vr6kSquare = "5760 × 5760", vr8kSquare = "8192 × 8192"
    var id: Self { self }

    var dimensions: (width: Int, height: Int) {
        switch self {
        case .hd: (1920, 1080)
        case .uhd: (3840, 2160)
        case .vr6k: (5760, 2880)
        case .vr8k: (7680, 3840)
        case .uhd8k: (7680, 4320)
        case .vr8kWide: (8192, 4096)
        case .vr6kSquare: (5760, 5760)
        case .vr8kSquare: (8192, 8192)
        }
    }
}

@MainActor
@Observable
final class ProbeModel {
    var writer = Writer.metal {
        didSet {
            // The sample videos are flat; a stereo layout would split one between the eyes.
            if writer == .mpv, layout != .mono, !isApplyingBatch {
                layout = .mono
            } else {
                settingChanged()
            }
        }
    }
    var surface = Surface.screen { didSet { settingChanged() } }
    var layout = StereoLayout.sideBySide { didSet { settingChanged() } }
    var packing = Packing.full { didSet { settingChanged() } }
    /// The longest side a target for video may have; a larger frame is scaled down.
    var maxEdge = 8192 { didSet { settingChanged() } }
    var pattern = Pattern.eyes { didSet { settingChanged() } }
    var format = TargetFormat.bgra8sRGB { didSet { settingChanged() } }
    var size = TargetSize.uhd { didSet { settingChanged() } }
    var framesPerSecond = 60.0 { didSet { settingChanged() } }
    var tonemaps = false { didSet { settingChanged() } }
    /// What mpv plays, and the brightest value it may write as a multiple of SDR white
    /// (above 1 only with RGBA16F).
    var videoURL = ProbeModel.sampleVideos[0].url { didSet { settingChanged() } }
    var headroom = 1.0 { didSet { settingChanged() } }
    /// Where the flat screen stands. Moved aside for simulator screenshots, where the
    /// controls window covers the middle of the view.
    var screenPosition: SIMD3<Float> = [0, 1.5, -3] { didSet { settingChanged() } }
    /// Extra mpv options for the next start, "name=value" separated by commas.
    var playerOptions = "" { didSet { settingChanged() } }

    /// The samples, then whatever video files are in the app's Documents folder (put
    /// there with the Files app or `devicectl device copy to`).
    static var videos: [(name: String, url: String)] {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        let names = (documents.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? [])
            .filter { ["mp4", "mkv", "mov", "m4v", "webm", "ts"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
        return names.map { (name: $0, url: documents!.appendingPathComponent($0).path) } + sampleVideos
    }

    static let sampleVideos: [(name: String, url: String)] = [
        ("HDR10 tone mapping test", "https://github.com/mpvkit/video-test/raw/master/resources/HDR10_ToneMapping_Test_240_1000_nits.mp4"),
        ("HDR", "https://github.com/mpvkit/video-test/raw/master/resources/hdr.mkv"),
        ("Dolby Vision P5", "https://github.com/mpvkit/video-test/raw/master/resources/DolbyVision_P5.mp4"),
        ("Dolby Vision P8", "https://github.com/mpvkit/video-test/raw/master/resources/DolbyVision_P8.mp4"),
        ("H.264 SDR", "https://vjs.zencdn.net/v/oceans.mp4"),
        ("PGS subtitles", "https://github.com/mpvkit/video-test/raw/master/resources/pgs_subtitle.mkv"),
    ]
    var flipsVertically = false { didSet { settingChanged() } }
    var swapsEyes = false { didSet { settingChanged() } }
    var immersion: any ImmersionStyle = .mixed

    private(set) var stats = PatternRenderer.Stats()
    private(set) var status = "Not started"
    var isSpaceOpen = false
    /// Whether the space is meant to be open: the system can close it on its own.
    var wantsSpace = false
    /// Nothing draws while the app is out of the foreground.
    var isInForeground = true {
        didSet {
            guard isInForeground != oldValue else { return }
            if isInForeground { rebuild() } else { stop() }
        }
    }

    /// What the immersive space shows; its one child is replaced on every change.
    let root = Entity()

    @ObservationIgnored private let device = MTLCreateSystemDefaultDevice()
    @ObservationIgnored private var renderer: PatternRenderer?
    @ObservationIgnored private var player: MPVSource?
    @ObservationIgnored private var playerStats: Task<Void, Never>?
    @ObservationIgnored private var materials: [Bool: ShaderGraphMaterial] = [:]
    @ObservationIgnored private var texture: TextureResource?
    @ObservationIgnored private var isReady = false

    func prepare() async {
        guard !isReady else { return }
        do {
            materials[false] = try await ShaderGraphMaterial(named: "/Root/Stereo", from: "Materials.usda", in: .main)
            materials[true] = try await ShaderGraphMaterial(named: "/Root/StereoToneMapped", from: "Materials.usda", in: .main)
            texture = try await TextureResource(image: Self.placeholder(), options: .init(semantic: .color))
            isReady = true
            rebuild()
        } catch {
            status = "Setup failed: \(error)"
            print("TextureProbe setup failed:", error)
        }
    }

    func stop() {
        renderer?.stop()
        renderer = nil
        playerStats?.cancel()
        playerStats = nil
        player?.stop()
        player = nil
        // The texture holds on to the queue it was last given, and with it to textures
        // that can add up to over a gigabyte. Without this the old queue is still there
        // when the next one is made, and the two together can get the app killed.
        root.children.removeAll()
        placement?.cancel()
        // Putting an image back does not do it (measured: the memory stays taken); a
        // queue is only let go of when another takes its place, so a tiny one does.
        if queueBytes > 0, let small = try? TextureResource.DrawableQueue(.init(
            pixelFormat: .bgra8Unorm, width: 16, height: 16, usage: [.renderTarget, .shaderRead], mipmapsMode: .none
        )) {
            texture?.replace(withDrawables: small)
        }
        shown = nil
        queueBytes = 0
        print("TextureProbe stopped, memory left:", os_proc_available_memory() >> 20, "MB")
    }

    func restart() {
        rebuild()
    }

    @ObservationIgnored private var isApplyingBatch = false

    private func settingChanged() {
        if !isApplyingBatch { rebuild() }
    }

    /// Sets several settings by name and rebuilds once. The names and values are those of
    /// the launch arguments ("writer", "format", "size", "layout", "surface", "pattern",
    /// "url", "headroom", "tonemaps", "fps"); the values are what the pickers show.
    func apply(_ settings: [String: String]) {
        isApplyingBatch = true
        if let value = settings["writer"].flatMap(Writer.init(rawValue:)) {
            writer = value
            if value == .mpv, settings["layout"] == nil { layout = .mono }
        }
        if let value = settings["format"].flatMap(TargetFormat.init(rawValue:)) { format = value }
        if let value = settings["size"].flatMap(TargetSize.init(rawValue:)) { size = value }
        if let value = settings["layout"].flatMap(StereoLayout.init(rawValue:)) { layout = value }
        if let value = settings["packing"].flatMap(Packing.init(rawValue:)) { packing = value }
        if let value = settings["maxEdge"].flatMap(Int.init) { maxEdge = value }
        if let value = settings["surface"].flatMap(Surface.init(rawValue:)) { surface = value }
        if let value = settings["pattern"].flatMap(Pattern.init(rawValue:)) { pattern = value }
        // A bare file name means a file in Documents.
        if let value = settings["url"] {
            videoURL = Self.videos.first { $0.name == value }?.url ?? value
        }
        if let value = settings["headroom"].flatMap(Double.init) { headroom = value }
        if let value = settings["fps"].flatMap(Double.init) { framesPerSecond = value }
        if let value = settings["tonemaps"] { tonemaps = value == "yes" }
        if let value = settings["options"] { playerOptions = value }
        if let parts = settings["position"]?.split(separator: ",").compactMap({ Float($0) }), parts.count == 3 {
            screenPosition = [parts[0], parts[1], parts[2]]
        }
        isApplyingBatch = false
        // An mpv command alone ("mpv=seek 30", "mpv=cycle pause") goes to the running
        // player; any setting starts it afresh.
        if let command = settings["mpv"], settings.count == 1 {
            player?.run(command)
            return
        }
        rebuild()
    }

    /// Remote control for a run where the person wearing the headset is only looking:
    /// a file "control.txt" in Documents, lines of "name=value", is applied and removed.
    /// It is put there from the Mac with `devicectl device copy to`.
    func watchControlFile() async {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        let file = documents.appendingPathComponent("control.txt")
        while !Task.isCancelled {
            if let text = try? String(contentsOf: file, encoding: .utf8) {
                try? FileManager.default.removeItem(at: file)
                var settings: [String: String] = [:]
                for line in text.split(whereSeparator: \.isNewline) {
                    guard let separator = line.firstIndex(of: "=") else { continue }
                    settings[String(line[..<separator])] = String(line[line.index(after: separator)...])
                }
                print("TextureProbe control:", settings)
                apply(settings)
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    @ObservationIgnored private var shown: PictureGeometry?
    @ObservationIgnored private var playerSerial = 0
    @ObservationIgnored private var queueBytes = 0
    @ObservationIgnored private var starting: Task<Void, Never>?
    @ObservationIgnored private let headSession = ARKitSession()
    @ObservationIgnored private var headTracking: WorldTrackingProvider?
    @ObservationIgnored private var placement: Task<Void, Never>?

    private func rebuild() {
        guard isReady, device != nil else { return }
        let held = queueBytes
        stop()
        // After the player is gone, which gives back its own memory at once.
        let before = os_proc_available_memory()
        starting?.cancel()
        starting = Task { [weak self] in
            // A queue's textures are not given back the moment it is let go of, but some
            // time within the next seconds. The next queue waits for that: the two
            // together can be over three gigabytes, which gets the app killed.
            let start = ContinuousClock.now
            while held > 0, os_proc_available_memory() < before + held * 4 / 5,
                  ContinuousClock.now - start < .seconds(4), !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
            }
            if held > 0 {
                print("TextureProbe waited", ContinuousClock.now - start, "for", held >> 20, "MB of queue, memory left:", os_proc_available_memory() >> 20, "MB")
            }
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    private func start() {
        guard isReady, let device, isInForeground else { return }
        stats = .init()
        do {
            if writer == .mpv {
                // The target is sized by the video, which is known only once it plays.
                try startPlayer()
                status = "mpv, \(format.rawValue), waiting for the video"
                print("TextureProbe running:", status)
                return
            }

            let (width, height) = size.dimensions
            let geometry = geometry(frameWidth: width, frameHeight: height)
            let queue = try show(geometry)
            let frameWriter: FrameWriter
            switch writer {
            case .metal:
                let span: Float = surface == .dome180 ? 180 : 360
                frameWriter = try MetalPatternWriter(
                    device: device, pixelFormat: format.pixelFormat,
                    settings: .init(
                        layout: Int32(StereoLayout.allCases.firstIndex(of: layout) ?? 0),
                        pattern: Int32(Pattern.allCases.firstIndex(of: pattern) ?? 0),
                        grid: surface == .screen ? [16, 9] : [span / 10, 18], framesPerSecond: framesPerSecond
                    )
                )
            case .placebo:
                guard let name = format.placeboName else { throw ProbeError.metalUnavailable }
                frameWriter = PlaceboWriter(formatName: name)
            case .mpv:
                return
            }
            let renderer = PatternRenderer(writer: frameWriter, drawables: queue, framesPerSecond: framesPerSecond)
            renderer.start { [weak self] stats in
                Task { @MainActor in
                    if stats.failuresPerSecond > 0 || stats.writerStatus != self?.stats.writerStatus {
                        print("TextureProbe:", stats.writerStatus ?? "", "failures/s", stats.failuresPerSecond, "presented/s", stats.presentedPerSecond)
                    }
                    self?.stats = stats
                }
            }
            self.renderer = renderer
            Task {
                // What the queue's textures took, once they have all been drawn to.
                try? await Task.sleep(for: .seconds(3))
                print("TextureProbe memory left with the queue in use:", os_proc_available_memory() >> 20, "MB")
            }
            status = "\(writer.rawValue), \(format.rawValue), \(geometry.targetWidth) × \(geometry.targetHeight)"
            print("TextureProbe running:", status)
        } catch {
            status = "Failed: \(error)"
            print("TextureProbe rebuild failed:", error)
        }
    }

    private func geometry(frameWidth: Int, frameHeight: Int) -> PictureGeometry {
        PictureGeometry(
            frameWidth: frameWidth, frameHeight: frameHeight, layout: layout, packing: packing,
            swapsEyes: swapsEyes, flipsVertically: flipsVertically, maxEdge: maxEdge
        )
    }

    /// Makes the texture, the material and the surface for a geometry, and returns the
    /// queue whose drawables are what gets shown.
    private func show(_ geometry: PictureGeometry) throws -> TextureResource.DrawableQueue {
        guard let texture, var material = materials[tonemaps] else { throw ProbeError.metalUnavailable }
        print("TextureProbe memory left before a", geometry.targetWidth, "×", geometry.targetHeight, format.rawValue, "queue:", os_proc_available_memory() >> 20, "MB")
        let queue = try TextureResource.DrawableQueue(.init(
            pixelFormat: format.pixelFormat, width: geometry.targetWidth, height: geometry.targetHeight,
            usage: [.renderTarget, .shaderRead], mipmapsMode: .none
        ))
        texture.replace(withDrawables: queue)
        // Three textures, as measured on the device.
        queueBytes = geometry.targetWidth * geometry.targetHeight * (format == .rgba16Float ? 8 : 4) * 3

        try material.setParameter(name: "Frame", value: .textureResource(texture))
        try material.setParameter(name: "LeftScale", value: .simd2Float(geometry.scale))
        try material.setParameter(name: "RightScale", value: .simd2Float(geometry.scale))
        try material.setParameter(name: "LeftOffset", value: .simd2Float(geometry.leftOffset))
        try material.setParameter(name: "RightOffset", value: .simd2Float(geometry.rightOffset))
        material.faceCulling = .none

        let entity: Entity
        switch surface {
        case .screen:
            let screen = geometry.screenSize(maxWidth: 3.2, maxHeight: 1.8)
            entity = ModelEntity(mesh: try Meshes.screen(width: screen.width, height: screen.height), materials: [material])
            entity.position = screenPosition
        case .dome180, .sphere360:
            let span: Float = surface == .dome180 ? 180 : 360
            let dome = ModelEntity(mesh: try Meshes.dome(radius: 10, longitudeSpan: span), materials: [material])
            // Shown once it is placed around the head.
            dome.isEnabled = false
            placement?.cancel()
            placement = Task { [weak self] in await self?.placeAroundHead(dome) }
            entity = dome
        }
        root.children.removeAll()
        root.addChild(entity)
        shown = geometry
        return queue
    }

    /// Centers a dome on the head and turns it to where the head faces, about the vertical
    /// axis only: the picture's top stays straight up however the head is tilted when
    /// playback starts. It does not follow the head afterwards.
    private func placeAroundHead(_ dome: Entity) async {
        // The system stops the session when the app leaves the foreground, and a provider
        // that was stopped does not run again: a new one is started.
        if headTracking?.state != .running, WorldTrackingProvider.isSupported {
            let provider = WorldTrackingProvider()
            try? await headSession.run([provider])
            headTracking = provider
        }
        var head: simd_float4x4?
        // The pose is not there in the first moments after the provider starts.
        for _ in 0..<40 where head == nil {
            head = headTracking?.queryDeviceAnchor(atTimestamp: CACurrentMediaTime())?.originFromAnchorTransform
            if head == nil { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard !Task.isCancelled else { return }
        if let head {
            let forward = -SIMD3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
            let up = SIMD3(head.columns.1.x, head.columns.1.y, head.columns.1.z)
            // Looking straight up or down, forward has no heading; the top of the head does.
            var heading = SIMD2(forward.x, forward.z)
            if simd_length(heading) < 0.2 { heading = forward.y > 0 ? -SIMD2(up.x, up.z) : SIMD2(up.x, up.z) }
            dome.position = SIMD3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
            dome.orientation = simd_quatf(angle: atan2(-heading.x, -heading.y), axis: [0, 1, 0])
            print("TextureProbe dome placed, heading", atan2(-heading.x, -heading.y) * 180 / .pi)
        } else {
            dome.position = [0, 1.5, 0]
            print("TextureProbe dome placed without a head pose")
        }
        dome.isEnabled = true
    }

    private func startPlayer() throws {
        let isFloat = format == .rgba16Float
        guard isFloat || format == .bgra8 || format == .bgra8sRGB else { throw ProbeError.metalUnavailable }
        let host = FrameTargetHost(
            format: isFloat ? MPV_FRAME_TARGET_FORMAT_RGBA16F : MPV_FRAME_TARGET_FORMAT_BGRA8,
            // A float texture is sampled as it is, so it takes linear values. An 8 bit
            // one takes sRGB-encoded values; whether an sRGB drawable encodes them a
            // second time on write is one of the things to look at.
            transfer: isFloat ? MPV_FRAME_TARGET_TRANSFER_LINEAR : MPV_FRAME_TARGET_TRANSFER_SRGB,
            headroom: isFloat ? Float(headroom) : 1
        )
        // mpv is told the layout the material applies, so that it draws subtitles once
        // for each eye instead of one line across both.
        var tag = ""
        switch layout {
        case .mono: break
        case .sideBySide: tag = "vf=format=stereo-in=\(swapsEyes ? "sbs2r" : "sbs2l"),"
        case .overUnder: tag = "vf=format=stereo-in=\(swapsEyes ? "ab2r" : "ab2l"),"
        }
        let options = (tag + playerOptions).split(separator: ",").compactMap { option -> (String, String)? in
            let parts = option.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
        }
        // Which start this is, so a size reported by a player already stopped is dropped.
        playerSerial += 1
        let serial = playerSerial
        let player = MPVSource(url: videoURL, host: host, extraOptions: options) { [weak self] width, height in
            Task { @MainActor in
                guard let self, self.playerSerial == serial, let player = self.player else { return }
                self.videoSizeKnown(width: width, height: height, host: host, player: player)
            }
        }
        guard let player else { throw ProbeError.metalUnavailable }
        self.player = player
        playerStats = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                let stats = player.takeStats()
                print("TextureProbe memory left:", os_proc_available_memory() >> 20, "MB")
                print("TextureProbe mpv:", String(format: "presented %.1f/s timeouts %.1f/s failed %.1f/s acquire %.2f ms render %.2f ms", stats.presentedPerSecond, stats.timeoutsPerSecond, stats.failuresPerSecond, stats.acquireMilliseconds, stats.renderMilliseconds), stats.writerStatus ?? "")
                self.stats = stats
            }
        }
    }

    /// The video's frame as displayed is known (or changed): size the target by it,
    /// build what shows it, and tell mpv there is something to draw to.
    private func videoSizeKnown(width: Int, height: Int, host: FrameTargetHost, player: MPVSource) {
        let geometry = geometry(frameWidth: width, frameHeight: height)
        guard geometry != shown else { return }
        do {
            let queue = try show(geometry)
            host.configure(drawables: queue, width: geometry.targetWidth, height: geometry.targetHeight)
            player.targetChanged()
            status = "mpv, \(format.rawValue), video \(width) × \(height), target \(geometry.targetWidth) × \(geometry.targetHeight), eye \(String(format: "%.3f", geometry.eyeAspect))"
            print("TextureProbe running:", status)
        } catch {
            status = "Failed: \(error)"
            print("TextureProbe target failed:", error)
        }
    }

    private static func placeholder() throws -> CGImage {
        let context = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let image = context?.makeImage() else { throw ProbeError.metalUnavailable }
        return image
    }
}
