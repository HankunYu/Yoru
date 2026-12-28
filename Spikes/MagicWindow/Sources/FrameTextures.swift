import Foundation
import Libmpv
import Metal
import QuartzCore

/// What mpv draws to: textures of the app's own, handed out one frame at a time through
/// the fork's frame target interface (`mpv/frame_target.h`), and read by the renderer.
///
/// A texture is in one of three places: being written by mpv, the last one finished
/// (what the renderer shows), or free. A texture the renderer still has in a command
/// buffer is not handed to mpv, so nothing is written while it is read.
final class FrameTextures: @unchecked Sendable {
    struct Format: Equatable {
        /// Linear values in 16-bit float, with room above white; or sRGB in 8 bits.
        var isExtendedRange: Bool
        var headroom: Float
        var pixelFormat: MTLPixelFormat { isExtendedRange ? .rgba16Float : .bgra8Unorm_srgb }
        var bytesPerPixel: Int { isExtendedRange ? 8 : 4 }
    }

    struct Stats {
        var written = 0, failed = 0, starved = 0
        var writeSeconds = 0.0
    }

    let device: MTLDevice
    private let count: Int
    private let lock = NSCondition()
    // -- protected by lock
    private var textures: [MTLTexture] = []
    private var readers: [Int] = []
    private var format = Format(isExtendedRange: false, headroom: 1)
    private var width = 0, height = 0
    private var generation: UInt64 = 0
    /// Index of the texture mpv writes, with the texture itself: it has to live until
    /// mpv is done with it even when the set was replaced meanwhile.
    private var writing: (index: Int, texture: MTLTexture, generation: UInt64)?
    private var latest: Int?
    private var token: UInt64 = 0
    private var acquiredAt = 0.0
    private var isStarved = false
    private var stats = Stats()
    private var storedRetry: (() -> Void)?

    /// Asks mpv to draw again: set by the player that draws here.
    var retry: (() -> Void)? {
        get { lock.withLock { storedRetry } }
        set { lock.withLock { storedRetry = newValue } }
    }

    init(device: MTLDevice, count: Int) {
        self.device = device
        self.count = count
    }

    /// Makes the textures, or other ones. mpv learns of it when it is told the target
    /// changed. Returns false when they could not be made.
    @discardableResult
    func configure(width: Int, height: Int, format: Format) -> Bool {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format.pixelFormat, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        var made: [MTLTexture] = []
        for index in 0..<count {
            guard let texture = device.makeTexture(descriptor: descriptor) else { return false }
            texture.label = "frame \(index)"
            made.append(texture)
        }
        lock.withLock {
            textures = made
            readers = Array(repeating: 0, count: count)
            latest = nil
            self.width = width
            self.height = height
            self.format = format
            generation += 1
        }
        return true
    }

    var description: String {
        lock.withLock {
            "\(width)×\(height) \(format.isExtendedRange ? "RGBA16F ×\(format.headroom)" : "BGRA8 sRGB"), \(count) textures, "
                + "\(width * height * format.bytesPerPixel * count / 1_048_576) MiB"
        }
    }

    func takeStats() -> Stats {
        lock.withLock {
            defer { stats = Stats() }
            return stats
        }
    }

    // MARK: - The renderer's side

    /// The last finished frame, held until `endRead` is called with the same index and
    /// generation.
    func beginRead() -> (texture: MTLTexture, index: Int, generation: UInt64, format: Format)? {
        lock.withLock {
            guard let latest else { return nil }
            readers[latest] += 1
            return (textures[latest], latest, generation, format)
        }
    }

    func endRead(index: Int, generation: UInt64) {
        let retry: (() -> Void)? = lock.withLock {
            guard generation == self.generation else { return nil }
            readers[index] -= 1
            if readers[index] == 0 { lock.broadcast() }
            guard isStarved, readers[index] == 0 else { return nil }
            isStarved = false
            return storedRetry
        }
        retry?()
    }

    // MARK: - mpv's side

    /// The struct for `mpv_set_frame_target`, holding a reference mpv gives back through
    /// `release`.
    func makeTarget() -> mpv_frame_target {
        mpv_frame_target(
            ctx: Unmanaged.passRetained(self).toOpaque(),
            describe: { context, description in
                Unmanaged<FrameTextures>.fromOpaque(context!).takeUnretainedValue().describe(&description!.pointee)
            },
            acquire: { context, generation, texture, token in
                Unmanaged<FrameTextures>.fromOpaque(context!).takeUnretainedValue()
                    .acquire(generation: generation, texture: texture!, token: token!)
            },
            complete: { context, token, presented in
                Unmanaged<FrameTextures>.fromOpaque(context!).takeUnretainedValue()
                    .complete(token: token, isPresented: presented != 0)
            },
            release: { context in
                print("MagicWindow: frame target released")
                Unmanaged<FrameTextures>.fromOpaque(context!).release()
            }
        )
    }

    private func describe(_ result: inout mpv_frame_target_desc) {
        lock.withLock {
            result.width = Int32(width)
            result.height = Int32(height)
            result.generation = generation
            result.format = format.isExtendedRange ? MPV_FRAME_TARGET_FORMAT_RGBA16F : MPV_FRAME_TARGET_FORMAT_BGRA8
            result.transfer = format.isExtendedRange ? MPV_FRAME_TARGET_TRANSFER_LINEAR : MPV_FRAME_TARGET_TRANSFER_SRGB
            result.headroom = format.isExtendedRange ? format.headroom : 1
        }
    }

    private func acquire(
        generation: UInt64, texture: UnsafeMutablePointer<UnsafeMutableRawPointer?>, token: UnsafeMutablePointer<UInt64>
    ) -> mpv_frame_target_status {
        lock.withLock {
            guard !textures.isEmpty else { return MPV_FRAME_TARGET_UNAVAILABLE }
            guard generation == self.generation else { return MPV_FRAME_TARGET_RECONFIGURE }
            // Not the one shown, and not one a command buffer still reads. The frame
            // shown before the last is read for a few milliseconds more, until the
            // display has drawn it once again: worth waiting for, not worth a texture.
            func free() -> Int? { textures.indices.first { $0 != latest && readers[$0] == 0 } }
            let deadline = Date(timeIntervalSinceNow: 0.012)
            while free() == nil, generation == self.generation, lock.wait(until: deadline) {}
            guard generation == self.generation else { return MPV_FRAME_TARGET_RECONFIGURE }
            guard let free = free() else {
                isStarved = true
                stats.starved += 1
                return MPV_FRAME_TARGET_UNAVAILABLE
            }
            writing = (free, textures[free], generation)
            self.token += 1
            token.pointee = self.token
            acquiredAt = CACurrentMediaTime()
            texture.pointee = Unmanaged.passUnretained(textures[free] as AnyObject).toOpaque()
            return MPV_FRAME_TARGET_OK
        }
    }

    private func complete(token: UInt64, isPresented: Bool) {
        lock.withLock {
            guard token == self.token, let writing else { return }
            self.writing = nil
            guard isPresented else {
                stats.failed += 1
                return
            }
            stats.written += 1
            stats.writeSeconds += CACurrentMediaTime() - acquiredAt
            // A frame of a set that was replaced meanwhile is not shown.
            if writing.generation == generation { latest = writing.index }
        }
    }
}
