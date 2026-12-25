import Libmpv
import CoreGraphics
import Metal
import Observation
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

    private func rebuild() {
        guard isReady, let device, let texture, var material = materials[tonemaps] else { return }
        stop()
        guard isInForeground else { return }
        stats = .init()
        do {
            let (width, height) = size.dimensions
            let queue = try TextureResource.DrawableQueue(.init(
                pixelFormat: format.pixelFormat, width: width, height: height,
                usage: [.renderTarget, .shaderRead], mipmapsMode: .none
            ))
            texture.replace(withDrawables: queue)

            // One eye's part of the frame as scale and offset on the texture coordinate.
            var scale = SIMD2<Float>(1, 1), second = SIMD2<Float>(0, 0)
            switch layout {
            case .mono: break
            case .sideBySide: scale.x = 0.5; second.x = 0.5
            case .overUnder: scale.y = 0.5; second.y = 0.5
            }
            // In an over-under frame the left eye is the top half, which is the upper
            // half of v only if v grows upward; the flip toggle settles which it is.
            var left = SIMD2<Float>(0, 0), right = second
            if layout == .overUnder, !flipsVertically { left = second; right = .zero }
            if swapsEyes { swap(&left, &right) }
            if flipsVertically {
                scale.y = -scale.y
                left.y = 1 - left.y
                right.y = 1 - right.y
            }
            try material.setParameter(name: "Frame", value: .textureResource(texture))
            try material.setParameter(name: "LeftScale", value: .simd2Float(scale))
            try material.setParameter(name: "RightScale", value: .simd2Float(scale))
            try material.setParameter(name: "LeftOffset", value: .simd2Float(left))
            try material.setParameter(name: "RightOffset", value: .simd2Float(right))
            material.faceCulling = .none

            let entity: Entity
            let grid: SIMD2<Float>
            switch surface {
            case .screen:
                entity = ModelEntity(mesh: try Meshes.screen(width: 3.2, height: 1.8), materials: [material])
                entity.position = screenPosition
                grid = [16, 9]
            case .dome180, .sphere360:
                let span: Float = surface == .dome180 ? 180 : 360
                let dome = ModelEntity(mesh: try Meshes.dome(radius: 10, longitudeSpan: span), materials: [material])
                // Centered on the head as it was when the space opened; it does not follow.
                let anchor = AnchorEntity(.head, trackingMode: .once)
                anchor.addChild(dome)
                entity = anchor
                grid = [span / 10, 18]
            }
            root.children.removeAll()
            root.addChild(entity)

            status = "\(writer.rawValue), \(format.rawValue), \(width) × \(height)"
            print("TextureProbe running:", status)
            if writer == .mpv {
                try startPlayer(drawables: queue, width: width, height: height)
                return
            }

            let frameWriter: FrameWriter
            switch writer {
            case .metal:
                frameWriter = try MetalPatternWriter(
                    device: device, pixelFormat: format.pixelFormat,
                    settings: .init(
                        layout: Int32(StereoLayout.allCases.firstIndex(of: layout) ?? 0),
                        pattern: Int32(Pattern.allCases.firstIndex(of: pattern) ?? 0),
                        grid: grid, framesPerSecond: framesPerSecond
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
        } catch {
            status = "Failed: \(error)"
            print("TextureProbe rebuild failed:", error)
        }
    }

    private func startPlayer(drawables: TextureResource.DrawableQueue, width: Int, height: Int) throws {
        let isFloat = format == .rgba16Float
        guard isFloat || format == .bgra8 || format == .bgra8sRGB else { throw ProbeError.metalUnavailable }
        let host = FrameTargetHost(drawables: drawables, description: .init(
            width: width, height: height,
            format: isFloat ? MPV_FRAME_TARGET_FORMAT_RGBA16F : MPV_FRAME_TARGET_FORMAT_BGRA8,
            // A float texture is sampled as it is, so it takes linear values. An 8 bit
            // one takes sRGB-encoded values; whether an sRGB drawable encodes them a
            // second time on write is one of the things to look at.
            transfer: isFloat ? MPV_FRAME_TARGET_TRANSFER_LINEAR : MPV_FRAME_TARGET_TRANSFER_SRGB,
            headroom: isFloat ? Float(headroom) : 1
        ))
        // A stereo frame fills the target whatever its shape: the target holds the two
        // eyes' pictures, and the surface they are put on has the proportions.
        let stretch = layout == .mono ? "" : "keepaspect=no,"
        let options = (stretch + playerOptions).split(separator: ",").compactMap { option -> (String, String)? in
            let parts = option.split(separator: "=", maxSplits: 1)
            return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
        }
        guard let player = MPVSource(url: videoURL, host: host, extraOptions: options) else { throw ProbeError.metalUnavailable }
        self.player = player
        playerStats = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                let stats = player.takeStats()
                print("TextureProbe mpv:", String(format: "presented %.1f/s timeouts %.1f/s failed %.1f/s acquire %.2f ms render %.2f ms", stats.presentedPerSecond, stats.timeoutsPerSecond, stats.failuresPerSecond, stats.acquireMilliseconds, stats.renderMilliseconds), stats.writerStatus ?? "")
                self.stats = stats
            }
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
