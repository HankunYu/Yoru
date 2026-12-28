import Foundation
import Metal

/// What mpv draws to when the picture goes on a surface: two textures of the app's own.
/// mpv writes one at the video's pace while the display reads the other at its own
/// (`SurfaceRenderer`), so the view turns smoothly whatever the video does.
///
/// A texture is in one of three states: written by mpv, the latest finished (what the
/// display reads), or free. Two are enough: mpv holds one for the whole of a frame's
/// interval and the display reads the other; the one shown before is read for a few
/// milliseconds more, until the display has drawn again, and `acquire` waits that long
/// (measured on an iPhone: a third texture bought nothing).
final class FrameTextures: FrameTarget, @unchecked Sendable {
    /// A finished frame taken for drawing, to be given back with `endRead`.
    struct Reading: @unchecked Sendable {
        let texture: MTLTexture
        let format: FrameTargetFormat
        /// Counts the finished frames: another number is another frame.
        let serial: UInt64
        fileprivate let index: Int
        fileprivate let generation: UInt64
    }

    static let count = 2
    /// How long mpv waits for the display to let go of a texture: less than a frame of
    /// any video, more than the display needs to draw once.
    private static let patience: TimeInterval = 0.012

    private let device: MTLDevice
    private let lock = NSCondition()
    // -- protected by lock
    private var textures: [MTLTexture] = []
    /// Command buffers reading each texture.
    private var readers: [Int] = []
    private var latest: Int?
    private var writing: (index: Int, generation: UInt64)?
    private var width = 0, height = 0
    private var format = FrameTargetFormat(isExtendedRange: false, headroom: 1)
    /// The size and format asked for, while the textures for them are still to be made.
    private var wanted: (width: Int, height: Int, format: FrameTargetFormat)?
    /// Textures out with mpv or with a command buffer, of any generation.
    private var busy = 0
    private var generation: UInt64 = 0
    private var token: UInt64 = 0
    private var serial: UInt64 = 0
    private var isStarved = false
    private var storedRetry: (@Sendable () -> Void)?
    private var storedFailure: (@Sendable () -> Void)?

    var retry: (@Sendable () -> Void)? {
        get { lock.withLock { storedRetry } }
        set { lock.withLock { storedRetry = newValue } }
    }

    /// Called, on any thread, when textures of the size asked for could not be made.
    var onFailure: (@Sendable () -> Void)? {
        get { lock.withLock { storedFailure } }
        set { lock.withLock { storedFailure = newValue } }
    }

    init(device: MTLDevice) {
        self.device = device
    }

    /// The bytes the textures take, or will once they are made.
    var byteCount: Int {
        lock.withLock {
            let size = wanted ?? (width, height, format)
            return size.width * size.height * size.format.bytesPerPixel * Self.count
        }
    }

    // MARK: - The app's side

    /// Asks for textures of this size and format; nothing happens if that is what there
    /// is. The ones there are go first, and the new ones are made only once nothing
    /// holds an old one: both sets at once can be more than the app is given (two 8K
    /// float sets are a gigabyte). Until then the target describes itself as not ready.
    func configure(width: Int, height: Int, format: FrameTargetFormat) {
        let notify = lock.withLock {
            let current = wanted ?? (self.width, self.height, self.format)
            guard current.width != width || current.height != height || current.format != format else {
                return [] as [(@Sendable () -> Void)?]
            }
            dropTextures()
            wanted = (width, height, format)
            return makeIfFree()
        }
        notify.forEach { $0?() }
    }

    /// Takes the textures away: mpv plays on without drawing until it is configured
    /// again.
    func unconfigure() {
        lock.withLock {
            dropTextures()
            wanted = nil
            width = 0
            height = 0
        }
    }

    /// The last finished frame, held until `endRead` is called with it.
    func beginRead() -> Reading? {
        lock.withLock {
            guard let latest else { return nil }
            readers[latest] += 1
            busy += 1
            return Reading(texture: textures[latest], format: format, serial: serial, index: latest, generation: generation)
        }
    }

    func endRead(_ reading: Reading) {
        let notify = lock.withLock {
            busy -= 1
            guard reading.generation == generation else { return makeIfFree() }
            readers[reading.index] -= 1
            guard readers[reading.index] == 0 else { return [] }
            lock.broadcast()
            guard isStarved else { return [] }
            isStarved = false
            return [storedRetry]
        }
        notify.forEach { $0?() }
    }

    // MARK: - mpv's side

    func describe() -> FrameTargetDescription {
        lock.withLock {
            // Not ready while the textures asked for are still to be made.
            let isReady = wanted == nil && !textures.isEmpty
            return FrameTargetDescription(
                width: isReady ? width : 0, height: isReady ? height : 0, format: format, generation: generation
            )
        }
    }

    func acquire(generation: UInt64) -> FrameTargetAcquisition {
        lock.withLock {
            guard !textures.isEmpty else { return .unavailable }
            guard generation == self.generation else { return .reconfigure }
            // Not the one shown, and not one a command buffer still reads.
            func free() -> Int? { textures.indices.first { $0 != latest && readers[$0] == 0 } }
            let deadline = Date(timeIntervalSinceNow: Self.patience)
            while free() == nil, generation == self.generation, lock.wait(until: deadline) {}
            guard generation == self.generation else { return .reconfigure }
            guard let free = free() else {
                // Asked again when the display lets go of one.
                isStarved = true
                return .unavailable
            }
            writing = (free, generation)
            busy += 1
            token += 1
            return .texture(textures[free], token: token)
        }
    }

    func complete(token: UInt64, isPresented: Bool) {
        let notify = lock.withLock {
            guard token == self.token, let writing else { return [] as [(@Sendable () -> Void)?] }
            self.writing = nil
            busy -= 1
            // A frame of a set that was replaced meanwhile is not shown.
            guard writing.generation == generation else { return makeIfFree() }
            if isPresented {
                latest = writing.index
                serial += 1
            }
            return []
        }
        notify.forEach { $0?() }
    }

    // MARK: - Private

    /// Lets go of the textures; whoever still holds one keeps it until done. Called
    /// with the lock held.
    private func dropTextures() {
        textures = []
        readers = []
        latest = nil
        isStarved = false
        generation += 1
        // Whoever waits for a free texture has nothing left to wait for.
        lock.broadcast()
    }

    /// Makes the textures asked for once nothing holds an old one. Called with the lock
    /// held; returns what is to be called without it.
    private func makeIfFree() -> [(@Sendable () -> Void)?] {
        guard let wanted, busy == 0 else { return [] }
        self.wanted = nil
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: wanted.format.pixelFormat, width: wanted.width, height: wanted.height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        var made: [MTLTexture] = []
        for _ in 0..<Self.count {
            guard let texture = device.makeTexture(descriptor: descriptor) else { break }
            made.append(texture)
        }
        guard made.count == Self.count else {
            width = 0
            height = 0
            return [storedFailure]
        }
        textures = made
        readers = Array(repeating: 0, count: Self.count)
        width = wanted.width
        height = wanted.height
        format = wanted.format
        generation += 1
        // mpv reads the description again and draws.
        return [storedRetry]
    }
}
