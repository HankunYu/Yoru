import Foundation
import Metal
import Testing
@testable import Yoru

/// Patches of known light and color, played by mpv into a texture as on the headset, and
/// the values read from it.
@Suite(.serialized) struct DisplayP3TexturesTests {
    @Test func hdrKeepsItsLightAndItsColors() async throws {
        let values = try await play("hdr10-patches", into: FrameTargetFormat(isExtendedRange: true, headroom: 2))
        // Greys of 0, 1, 18, 100, 203 and 1000 nits, with 203 for white. Black is black,
        // everything up to white is as it is in the file, and the peak is where the display
        // ends.
        #expect(values[0].x < 0.0002)
        for (index, nits) in [(1, Float(1)), (2, 18), (3, 100), (4, 203)] {
            #expect(abs(values[index].x / (nits / 203) - 1) < 0.03, "\(nits) nits: \(values[index])")
        }
        #expect(values[5].x > 1.95 && values[5].x <= 2.01, "1000 nits: \(values[5])")
        // The red and the green of Display P3 at 100 nits, which BT.709 does not have.
        for (color, channel) in [(values[6], 0), (values[7], 1)] {
            #expect(color[channel] > 0.4 && color[channel] < 0.55, "\(color)")
            #expect((0..<3).allSatisfy { $0 == channel || abs(color[$0]) < 0.03 }, "\(color)")
        }
    }

    /// In a window: the same textures, with nothing in them above white.
    @Test func hdrInAWindowStaysWithinWhite() async throws {
        let format = FrameTargetFormat(isExtendedRange: true, headroom: 2)
        let values = try await play("hdr10-patches", into: format, headroom: DisplayP3Textures.roomHeadroom)
        #expect(values[0].x < 0.0002, "black: \(values[0])")
        #expect(abs(values[2].x / (Float(18) / 203) - 1) < 0.05, "18 nits: \(values[2])")
        #expect(zip(values[2...4], values[3...5]).allSatisfy { $0.x + 0.03 < $1.x }, "\(values)")
        #expect(values[5].x > 0.95)
        #expect(values.allSatisfy { $0.max() <= 1.01 }, "\(values)")
    }

    @Test func hlgIsAsBrightAsPQInAWindow() async throws {
        let format = FrameTargetFormat(isExtendedRange: true, headroom: 2)
        let window = DisplayP3Textures.roomHeadroom
        let hlg = try await play("hlg-patches", into: format, headroom: window)
        let pq = try await play("hdr10-patches", into: format, headroom: window)
        for index in 0..<6 {
            #expect(abs(hlg[index].x - pq[index].x) < 0.01 + pq[index].x * 0.03, "\(hlg[index]), \(pq[index])")
        }
    }

    /// Above white mpv fits HLG to the peak: a quarter of it for its white, none of it pressed.
    @Test func hlgIsFittedToThePeakInTheSpace() async throws {
        let values = try await play("hlg-patches", into: FrameTargetFormat(isExtendedRange: true, headroom: 2))
        #expect(values[0].x < 0.0002, "black: \(values[0])")
        #expect(values[4].x > 0.45 && values[4].x < 0.55, "its white: \(values[4])")
        #expect(values[5].x > 1.95 && values[5].x <= 2.01, "its peak: \(values[5])")
    }

    @Test func hdrTurnedOffStaysWithinWhite() async throws {
        let values = try await play("hdr10-patches", into: FrameTargetFormat(isExtendedRange: false, headroom: 1))
        #expect(values[0].x < 0.005, "black: \(values[0])")
        // Apart still, from 18 nits to 1000.
        #expect(zip(values[2...4], values[3...5]).allSatisfy { $0.x + 0.03 < $1.x })
        #expect(values[5].x > 0.95)
    }

    @Test func sdrComesOutInDisplayP3() async throws {
        let values = try await play("sdr-patches", isHDR: false, into: FrameTargetFormat(isExtendedRange: false, headroom: 1))
        // What Core Graphics makes of the file's sRGB values in Display P3.
        let expected: [SIMD3<Float>] = [
            [0, 0, 0], [128, 128, 128], [255, 255, 255], [184, 63, 57], [100, 197, 75], [50, 50, 192], [216, 174, 145], [20, 20, 20],
        ]
        for (value, wanted) in zip(values, expected) {
            #expect(isNear(value * 255, wanted, within: 2.5), "\(value * 255), not \(wanted)")
        }
    }

    private func isNear(_ value: SIMD3<Float>, _ wanted: SIMD3<Float>, within tolerance: Float) -> Bool {
        let distance = value - wanted
        return max(abs(distance.x), abs(distance.y), abs(distance.z)) <= tolerance
    }

    /// The middle of each of the eight patches of a file in Fixtures.
    private func play(
        _ name: String, isHDR: Bool = true, into format: FrameTargetFormat,
        headroom: Float = DisplayP3Textures.headroom
    ) async throws -> [SIMD3<Float>] {
        let file = try #require(Bundle(for: ReadableTarget.self).path(forResource: name, ofType: "mkv"))
        let target = try #require(ReadableTarget(width: 512, height: 64, format: format))
        let options = [
            ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk-texture"), ("keep-open", "yes"),
        ].map { (name: $0.0, value: $0.1) } + DisplayP3Textures.options
            + DisplayP3Textures.settings(isHDR: isHDR, isExtendedRange: format.isExtendedRange, headroom: headroom)
        let config = FileManager.default.temporaryDirectory.appending(path: "mpv-\(UUID().uuidString)")
        let player = try MPVPlayer(output: .textures(target), configDirectory: config, options: options)
        player.command("loadfile", file)
        // The simulator's first renderer after a boot can take many seconds.
        let start = ContinuousClock.now
        while target.drawnCount < 3, ContinuousClock.now - start < .seconds(20) {
            try await Task.sleep(for: .milliseconds(50))
        }
        await withCheckedContinuation { continuation in player.destroy { continuation.resume() } }
        try #require(target.drawnCount > 0)
        let gain = DisplayP3Textures.gain(isExtendedRange: format.isExtendedRange)
        return target.row(at: 32).enumerated().filter { $0.offset % 64 == 32 }.map { $0.element * gain }
    }
}

/// A target of one texture whose values can be read once the player is gone.
private final class ReadableTarget: FrameTarget, @unchecked Sendable {
    private let format: FrameTargetFormat
    private let texture: MTLTexture
    private let queue: MTLCommandQueue
    private let lock = NSLock()
    // -- protected by lock
    private var storedRetry: (@Sendable () -> Void)?
    private var token: UInt64 = 0
    private var drawn = 0

    init?(width: Int, height: Int, format: FrameTargetFormat) {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format.pixelFormat, width: width, height: height, mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        self.format = format
        self.queue = queue
        self.texture = texture
    }

    var retry: (@Sendable () -> Void)? {
        get { lock.withLock { storedRetry } }
        set { lock.withLock { storedRetry = newValue } }
    }

    var drawnCount: Int { lock.withLock { drawn } }

    func describe() -> FrameTargetDescription {
        FrameTargetDescription(width: texture.width, height: texture.height, format: format, generation: 1)
    }

    func acquire(generation: UInt64) -> FrameTargetAcquisition {
        let token = lock.withLock {
            self.token += 1
            return self.token
        }
        return .texture(texture, token: token)
    }

    func complete(token: UInt64, isPresented: Bool) {
        guard isPresented else { return }
        lock.withLock { drawn += 1 }
    }

    /// The values as they are stored: linear for an extended range, sRGB coded for 8 bits.
    func row(at y: Int) -> [SIMD3<Float>] {
        let length = texture.width * format.bytesPerPixel
        guard let buffer = queue.device.makeBuffer(length: length), let commands = queue.makeCommandBuffer(),
              let blit = commands.makeBlitCommandEncoder() else { return [] }
        blit.copy(
            from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: y, z: 0),
            sourceSize: MTLSize(width: texture.width, height: 1, depth: 1),
            to: buffer, destinationOffset: 0, destinationBytesPerRow: length, destinationBytesPerImage: length
        )
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if format.isExtendedRange {
            let values = buffer.contents().assumingMemoryBound(to: SIMD4<Float16>.self)
            return (0..<texture.width).map { SIMD3(Float(values[$0].x), Float(values[$0].y), Float(values[$0].z)) }
        }
        let values = buffer.contents().assumingMemoryBound(to: SIMD4<UInt8>.self)
        // Stored as blue, green, red.
        return (0..<texture.width).map { SIMD3(Float(values[$0].z), Float(values[$0].y), Float(values[$0].x)) / 255 }
    }
}
