import CoreGraphics
import Foundation
import Libmpv

/// Grabs one frame of a media file with a short-lived, offscreen mpv instance.
///
/// AVFoundation cannot read most of what Yoru plays (mkv, rmvb, ...), so thumbnails come
/// from the same libmpv that plays the file, through its software render API: no window,
/// no GPU context, software decoding. Each call owns a fresh instance, so nothing leaks
/// from one file to the next. Calls block; run them off the main thread.
enum ThumbnailRenderer {
    /// Bumped whenever rendering changes in a way that makes cached thumbnails stale.
    static let version = 6
    static let width = 640
    static let height = 360

    private static let timeout: TimeInterval = 8

    private static let options: [(String, String)] = [
        ("vo", "libmpv"),
        ("ao", "null"),
        ("aid", "no"),
        ("sid", "no"),
        ("pause", "yes"),
        // A keyframe a little way in: past logos and black leaders, and cheap to reach.
        ("start", "10%"),
        ("hr-seek", "no"),
        ("hwdec", "no"),
        // The software renderer draws frames as decoded; a rotation it is told about
        // only moves the rectangle it reads from, off the frame. Turned here instead.
        ("video-rotate", "no"),
        // Nor does it apply Dolby Vision, so the frame is the base layer; without this
        // mpv would still describe it as the processed picture (PQ for an HLG base).
        // Profile 5 has no usable base layer and is drawn by `dolbyVisionFilter` instead.
        ("vf", "format=dolbyvision=no"),
        ("keep-open", "yes"),
        // The whole frame, pulled to the size it is drawn at: what is cut off for a
        // thumbnail is cut off here, from a picture drawn in the frame's own shape.
        ("keepaspect", "no"),
        ("load-scripts", "no"),
        ("osc", "no"),
        ("ytdl", "no"),
        ("osd-level", "0"),
        ("cache", "no"),
        ("demuxer-readahead-secs", "0"),
        ("input-default-bindings", "no"),
        ("terminal", "no"),
    ]

    /// Draws profile 5 Dolby Vision, whose base layer is in Dolby's own color space (IPT)
    /// and means nothing until the metadata of each frame maps it to RGB. The software
    /// renderer cannot do that; FFmpeg's libplacebo filter does it on the GPU (Vulkan, a
    /// device of its own) and hands back an SDR picture, already scaled to cover the
    /// thumbnail. Costs about 0.7 s more than other videos on an iPhone.
    private static let dolbyVisionFilter = "lavfi=[libplacebo=w=\(width):h=\(height)"
        + ":force_original_aspect_ratio=increase:colorspace=bt709:color_primaries=bt709"
        + ":color_trc=iec61966-2-1:range=pc:format=yuv420p:apply_dolbyvision=1]"

    /// What of the frame the picture holds.
    enum Framing {
        /// As much as fills the picture's 16:9, the rest cut off: a thumbnail.
        case cover
        /// All of it, pulled to the picture's shape: for looking at how it is laid out.
        case whole
        /// No frame at all: only what the file says of itself, with nothing decoded.
        case none
    }

    /// Opens a file and returns a frame (nil if it has no picture or cannot be read)
    /// together with what was learned about the file.
    ///
    /// - Parameters:
    ///   - decodesLargePictures: Whether a picture beyond 4K is decoded at all. Not
    ///     beside a player, whose own frames of such a file leave no room for more.
    ///   - isCancelled: Asked often while working. Once it says yes the render gives up
    ///     at once, frees its decoder and returns nil: nothing was learned.
    static func render(
        _ playback: PlaybackLocation, framing: Framing = .cover, decodesLargePictures: Bool = true,
        isCancelled: () -> Bool = { false }
    ) -> (image: CGImage?, info: MediaInfo)? {
        var info = MediaInfo()
        // Declared first so that it runs last: the turn is given up only once the handle,
        // and the frames it holds, are gone.
        var holdsLargeDecode = false
        defer {
            if holdsLargeDecode {
                largeDecodes.unlock()
            }
        }
        guard let handle = mpv_create() else { return (nil, info) }
        var streamProtocols: [MPVStreamProtocol] = []
        // The protocols must outlive the handle: mpv closes its streams while shutting down.
        defer { withExtendedLifetime(streamProtocols) { mpv_terminate_destroy(handle) } }
        for (name, value) in options {
            mpv_set_option_string(handle, name, value)
        }
        mpv_request_log_messages(handle, "no")
        guard mpv_initialize(handle) >= 0, let context = makeRenderContext(handle) else {
            return (nil, info)
        }
        defer { mpv_render_context_free(context) }
        streamProtocols = MediaSources.streamProtocols.map { scheme, opener in
            MPVStreamProtocol.register(scheme, opener: opener, on: handle)
        }

        // Called once the file's tracks are known and before any is decoded, which is
        // where the picture's size decides how, or whether, to decode it.
        mpv_hook_add(handle, 0, "on_preloaded", 0)

        var arguments: [UnsafePointer<CChar>?] = [strdup("loadfile"), strdup(playback.location), nil].map { UnsafePointer($0) }
        defer { arguments.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        guard mpv_command(handle, &arguments) >= 0 else { return (nil, info) }

        var deadline = Date().addingTimeInterval(timeout)
        var rotation = 0
        var isLoaded = false
        while Date() < deadline {
            if isCancelled() { return nil }
            guard let event = mpv_wait_event(handle, 0.02)?.pointee else { break }
            switch event.event_id {
            case MPV_EVENT_HOOK:
                guard let hook = event.data?.assumingMemoryBound(to: mpv_event_hook.self).pointee else { break }
                info.duration = double(handle, "duration")
                if let track = firstVideoTrack(handle) {
                    info.width = track.width
                    info.height = track.height
                    rotation = track.rotation
                    info.isHDR = track.dolbyVisionProfile != nil
                    info.declaration = track.declaration
                    if framing == .none {
                        mpv_set_property_string(handle, "vid", "no")
                        mpv_hook_continue(handle, hook.id)
                        return (nil, info)
                    }
                    var plan = decodingPlan(width: track.width, height: track.height, codec: track.codec)
                    if plan == .hardwareOnly, !decodesLargePictures { plan = .skip }
                    switch plan {
                    case .software:
                        break
                    case .hardwareOnly:
                        // One at a time, however many thumbnails are being made: even
                        // the hardware decoder's frames are a hundred megabytes each.
                        while !largeDecodes.try() {
                            if isCancelled() { return nil }
                            Thread.sleep(forTimeInterval: 0.02)
                        }
                        holdsLargeDecode = true
                        deadline = Date().addingTimeInterval(timeout)
                        mpv_set_property_string(handle, "hwdec", "videotoolbox-copy")
                        mpv_set_property_string(handle, "vd-lavc-software-fallback", "no")
                    case .skip:
                        // Let the load finish with no video selected, so nothing is decoded.
                        mpv_set_property_string(handle, "vid", "no")
                        mpv_hook_continue(handle, hook.id)
                        return (nil, info)
                    }
                    if track.dolbyVisionProfile == 5 {
                        #if targetEnvironment(simulator)
                        // The simulator's Metal ends the app when libplacebo reads the
                        // picture back; such a video gets the placeholder there.
                        mpv_set_property_string(handle, "vid", "no")
                        mpv_hook_continue(handle, hook.id)
                        return (nil, info)
                        #else
                        mpv_set_property_string(handle, "vf", dolbyVisionFilter)
                        #endif
                    }
                }
                mpv_hook_continue(handle, hook.id)
            case MPV_EVENT_FILE_LOADED:
                isLoaded = true
                info.duration = double(handle, "duration") ?? info.duration
            case MPV_EVENT_END_FILE, MPV_EVENT_SHUTDOWN:
                return (nil, info)
            default:
                break
            }
            // Also lets the render context process the core's requests (e.g. reconfiguration).
            let flags = mpv_render_context_update(context)
            guard isLoaded, flags & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0 else { continue }

            info.width = int(handle, "video-params/w") ?? info.width
            info.height = int(handle, "video-params/h") ?? info.height
            // A libmpv that does not pass the container's word on still knows it here.
            if info.declaration?.stereoMode == nil, let mode = string(handle, "video-params/stereo-in"), mode != "mono" {
                info.declaration = info.declaration ?? PictureDeclaration()
                info.declaration?.stereoMode = mode
            }
            // As the frame leaves the filters, where Dolby Vision is set aside: the decoder
            // still describes the picture the enhancement would have made.
            let transfer = string(handle, "video-out-params/gamma") ?? string(handle, "video-params/gamma")
            let primaries = string(handle, "video-out-params/primaries") ?? string(handle, "video-params/primaries")
            info.isHDR = info.isHDR || transfer == "pq" || transfer == "hlg"
            // A frame can fail to render while the video's size is still settling (a
            // still holding several pictures); the next update brings another.
            // For a thumbnail the frame is drawn in its own shape, large enough to cover
            // the thumbnail, and the thumbnail cut from its middle: the one drawing is
            // also the whole frame, which the picture's layout is told by. (Drawn a
            // second time with other settings, the renderer sometimes gave a frame it
            // had not yet taken the change in for.)
            let shape = int(handle, "video-out-params/dw").flatMap { width in
                int(handle, "video-out-params/dh").map { CGSize(width: width, height: $0) }
            }
            let size = framing == .cover ? coveringSize(for: shape) : (width: width, height: height)
            if let whole = renderFrame(context, width: size.width, height: size.height, transfer: transfer, primaries: primaries) {
                info.sample = FrameSample(rotated(whole, clockwise: rotation))
                let image = whole.cropping(to: CGRect(
                    x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height
                )) ?? whole
                return (rotated(image, clockwise: rotation), info)
            }
        }
        return (nil, info)
    }

    /// The size a frame of `shape` is drawn at to cover the thumbnail without being
    /// pulled out of shape: one side the thumbnail's, the other as long as the frame's
    /// proportions make it. The width in steps of 16, which the renderer's rows need;
    /// a frame many times longer than high is not followed all the way.
    static func coveringSize(for shape: CGSize?) -> (width: Int, height: Int) {
        guard let shape, shape.width > 0, shape.height > 0 else { return (width, height) }
        let longest = 2560
        if shape.width * CGFloat(height) >= shape.height * CGFloat(width) {
            let wide = Int((CGFloat(height) * shape.width / shape.height / 16).rounded()) * 16
            return (min(max(wide, width), longest), height)
        }
        let high = Int((CGFloat(width) * shape.height / shape.width).rounded())
        return (width, min(max(high, height), longest))
    }

    // MARK: - Memory

    /// How a picture of a given size may be decoded for its thumbnail.
    enum DecodingPlan: Equatable {
        case software
        /// By the hardware decoder, and not at all if that fails.
        case hardwareOnly
        case skip
    }

    /// The largest picture decoded in software: a little over 4K.
    static let softwarePixelLimit = 4096 * 2304
    private static let largeDecodes = NSLock()

    /// Software decoding holds a frame per thread and per reference, each a hundred
    /// megabytes at 8K, and several thumbnails are made at once: enough for the system to
    /// end the app. Beyond 4K only the hardware decoder is used, one video at a time; it
    /// exists for H.264 and HEVC, and other large videos get no thumbnail. A still image
    /// is a single frame and always decoded.
    static func decodingPlan(width: Int?, height: Int?, codec: String?) -> DecodingPlan {
        guard let width, let height, width * height > softwarePixelLimit else { return .software }
        switch codec {
        case "h264", "hevc": return .hardwareOnly
        case "mjpeg", "png", "webp", "bmp", "tiff", "gif": return .software
        default: return .skip
        }
    }

    /// Turns a frame the way the file asks it to be shown. Quarter turns swap its sides.
    static func rotated(_ image: CGImage, clockwise degrees: Int) -> CGImage {
        let turns = ((degrees % 360) + 360) % 360 / 90
        guard turns != 0 else { return image }
        let (width, height) = (image.width, image.height)
        let size = turns % 2 == 1 ? (height, width) : (width, height)
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let context = CGContext(
            data: nil, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo
        ) else { return image }
        context.translateBy(x: CGFloat(size.0) / 2, y: CGFloat(size.1) / 2)
        // Core Graphics turns counterclockwise for positive angles.
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(width) / 2, y: -CGFloat(height) / 2, width: CGFloat(width), height: CGFloat(height)))
        return context.makeImage() ?? image
    }

    private static func firstVideoTrack(
        _ handle: OpaquePointer
    ) -> (
        id: Int, width: Int?, height: Int?, codec: String?, rotation: Int, dolbyVisionProfile: Int?,
        declaration: PictureDeclaration?
    )? {
        let videos = (0..<(int(handle, "track-list/count") ?? 0)).filter { string(handle, "track-list/\($0)/type") == "video" }
        // A cover picture is a video track too, and not the film.
        let films = videos.filter { string(handle, "track-list/\($0)/albumart") != "yes" }
        for index in films.isEmpty ? videos : films {
            guard let id = int(handle, "track-list/\(index)/id") else { continue }
            return (
                id,
                int(handle, "track-list/\(index)/demux-w"),
                int(handle, "track-list/\(index)/demux-h"),
                string(handle, "track-list/\(index)/codec"),
                int(handle, "track-list/\(index)/demux-rotation") ?? 0,
                int(handle, "track-list/\(index)/dolby-vision-profile"),
                declaration(handle, "track-list/\(index)")
            )
        }
        return nil
    }

    /// What the container says of a track's picture: the `demux-…` properties Yoru's
    /// libmpv has for it. Nil where it says nothing.
    private static func declaration(_ handle: OpaquePointer, _ track: String) -> PictureDeclaration? {
        var result = PictureDeclaration()
        result.stereoMode = string(handle, "\(track)/demux-stereo-mode")
        result.projection = string(handle, "\(track)/demux-projection")
        result.horizontalFieldOfView = double(handle, "\(track)/demux-horizontal-fov")
        result.cubeLayout = int(handle, "\(track)/demux-projection-layout")
        result.cubePadding = int(handle, "\(track)/demux-projection-padding")
        if let left = double(handle, "\(track)/demux-projection-bound-left"),
           let top = double(handle, "\(track)/demux-projection-bound-top"),
           let right = double(handle, "\(track)/demux-projection-bound-right"),
           let bottom = double(handle, "\(track)/demux-projection-bound-bottom") {
            result.region = SphereRegion(left: left, top: top, right: right, bottom: bottom)
        }
        if let yaw = double(handle, "\(track)/demux-projection-yaw"),
           let pitch = double(handle, "\(track)/demux-projection-pitch"),
           let roll = double(handle, "\(track)/demux-projection-roll") {
            result.pose = SpherePose(yaw: yaw, pitch: pitch, roll: roll)
        }
        return result.isEmpty ? nil : result
    }

    // MARK: - Private

    private static func makeRenderContext(_ handle: OpaquePointer) -> OpaquePointer? {
        "sw".withCString { api in
            var parameters = [
                mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: api)),
                mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
            ]
            var context: OpaquePointer?
            return mpv_render_context_create(&context, handle, &parameters) >= 0 ? context : nil
        }
    }

    private static func renderFrame(
        _ context: OpaquePointer, width: Int, height: Int, transfer: String?, primaries: String?
    ) -> CGImage? {
        var stride = width * 4
        let bytesPerRow = stride
        let byteCount = bytesPerRow * height
        // libmpv asks for a 64-byte aligned buffer and stride.
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: 64)
        defer { buffer.deallocate() }
        var size = [Int32(width), Int32(height)]
        var blockForTargetTime: Int32 = 0

        let status = "bgr0".withCString { format in
            size.withUnsafeMutableBufferPointer { size in
                withUnsafeMutablePointer(to: &stride) { stride in
                    withUnsafeMutablePointer(to: &blockForTargetTime) { blockForTargetTime in
                        var parameters = [
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: size.baseAddress),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(mutating: format)),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: stride),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: buffer),
                            mpv_render_param(type: MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, data: blockForTargetTime),
                            mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
                        ]
                        return mpv_render_context_render(context, &parameters)
                    }
                }
            }
        }
        guard status >= 0 else { return nil }

        // The software renderer only converts YUV to RGB: the pixels keep the video's
        // transfer function and primaries. They are tagged with its color space and
        // converted to sRGB by Core Graphics.
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let source = CGColorSpace(name: colorSpaceName(transfer: transfer, primaries: primaries)),
              let provider = CGDataProvider(data: Data(bytes: buffer, count: byteCount) as CFData),
              let tagged = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
                  space: source, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo), provider: provider,
                  decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ),
              let target = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo
              )
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        if transfer == "pq" || transfer == "hlg" {
            // HDR is tone mapped as ITU-R recommends for HDR to SDR, which is how the
            // system's own SDR pictures of such video look (AVFoundation, Photos).
            // Drawing it plainly clips PQ and leaves HLG too bright.
            target.draw(tagged, in: rect, by: .ituRecommended, options: nil)
        } else {
            target.draw(tagged, in: rect)
        }
        return target.makeImage()
    }

    private static func colorSpaceName(transfer: String?, primaries: String?) -> CFString {
        switch transfer {
        case "pq": CGColorSpace.itur_2100_PQ
        case "hlg": CGColorSpace.itur_2100_HLG
        case "srgb": CGColorSpace.sRGB
        default: primaries == "bt.2020" ? CGColorSpace.itur_2020 : CGColorSpace.itur_709
        }
    }

    private static func double(_ handle: OpaquePointer, _ name: String) -> Double? {
        var value = 0.0
        return mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &value) >= 0 ? value : nil
    }

    private static func int(_ handle: OpaquePointer, _ name: String) -> Int? {
        var value: Int64 = 0
        return mpv_get_property(handle, name, MPV_FORMAT_INT64, &value) >= 0 ? Int(value) : nil
    }

    private static func string(_ handle: OpaquePointer, _ name: String) -> String? {
        guard let value = mpv_get_property_string(handle, name) else { return nil }
        defer { mpv_free(value) }
        return String(cString: value)
    }
}
