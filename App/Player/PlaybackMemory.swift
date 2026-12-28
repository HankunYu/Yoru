import Foundation
import os

/// Whether a video can be played within the memory the system grants the app.
///
/// Playing holds a few dozen decoded frames at once: decoder threads, reference frames
/// and the display queue. At 8192×8192 that is several gigabytes, more than a phone gives
/// one app, and the system ends the app without a word. Declining to open such a video
/// keeps the app and says why.
enum PlaybackMemory {
    /// What a way of playing takes, apart from the video's size.
    struct Plan: Equatable, Sendable {
        /// Frames held at once: footprint divided by the size of a frame.
        var framesHeld: Int
        /// Textures of the frame's size the app keeps beside the decoder's frames.
        var textureCount = 0

        #if os(visionOS)
        /// Measured on a Vision Pro with 8192×8192 HEVC, 8 and 10 bit: about 14 frames
        /// are held once playing, and both files play with room to spare.
        static let standard = Plan(framesHeld: 16)
        #else
        /// Measured on an iPhone with 4K to 8K video in software (VP8, VP9) and hardware
        /// (HEVC) decoding, drawn straight to the layer.
        static let standard = Plan(framesHeld: 36)
        /// A picture drawn on a surface on iOS: the hardware decoder alone (a large
        /// picture is not decoded in software there) and the two textures it is drawn
        /// into. Measured on an iPhone with 8192×4096 HEVC, 10 bit: 1.9 GiB in all with
        /// 8-bit textures, about 15 frames beside them.
        static let surface = Plan(framesHeld: 16, textureCount: 2)
        #endif
    }

    /// The share of the app's memory limit a video may plan to use.
    static let usableShare = 0.8

    /// The bytes playing a video of this size is expected to take.
    static func bytesNeeded(width: Int, height: Int, pixelFormat: String?, plan: Plan = .standard) -> Int64 {
        // 4:2:0 with one byte a sample, or two for more than 8 bits.
        let isDeep = ["10", "12", "14", "16"].contains { pixelFormat?.contains($0) ?? false }
        let pixels = Int64(width) * Int64(height)
        let frame = pixels * 3 / 2 * (isDeep ? 2 : 1)
        // Whether the textures are float is known only with the first frame: a deep
        // picture is taken to need them.
        let texture = pixels * (isDeep ? 8 : 4)
        return frame * Int64(plan.framesHeld) + texture * Int64(plan.textureCount)
    }

    static func fits(width: Int, height: Int, pixelFormat: String?, limit: Int64?, plan: Plan = .standard) -> Bool {
        // Nothing to hold the video against: let it play.
        guard let limit else { return true }
        return Double(bytesNeeded(width: width, height: height, pixelFormat: pixelFormat, plan: plan)) <= Double(limit) * usableShare
    }

    /// The most pixels the textures a video is drawn into may have, where the app makes
    /// them itself. A video that fits is never drawn smaller; one that does not
    /// gets the largest size that does, not a fixed step down.
    ///
    /// - Parameters:
    ///   - available: What the app may still take, read once the first frame is out.
    ///   - frameWidth, frameHeight: The decoded frame.
    ///   - bytesPerPixel: Of the textures.
    ///   - textureCount: How many of them are held at once.
    static func targetPixelLimit(
        available: Int64, frameWidth: Int, frameHeight: Int, bytesPerPixel: Int, textureCount: Int = 3
    ) -> Int {
        // Nothing to hold it against, as in the simulator.
        guard available > 0 else { return .max }
        // The decoder goes on filling up after its first frame: six more frames were
        // measured (8192×8192, 10 bit), counted here at two bytes a sample whatever the
        // depth.
        let decoderGrowth = Int64(frameWidth) * Int64(frameHeight) * 3 * 6
        let spare = available - decoderGrowth - targetReserve
        return max(Int(spare / Int64(bytesPerPixel * textureCount)), smallestTarget)
    }

    /// What is left alone when sizing the textures.
    static let targetReserve: Int64 = 400 << 20
    /// Below this nothing is gained that would keep a video playing.
    static let smallestTarget = 1920 * 1080

    /// The most memory the system lets this app use: what it uses now and what it may
    /// still take. Nil where the system does not say, as in the simulator.
    static var limit: Int64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let available = Int64(os_proc_available_memory())
        guard result == KERN_SUCCESS, available > 0 else { return nil }
        return Int64(info.phys_footprint) + available
    }
}
