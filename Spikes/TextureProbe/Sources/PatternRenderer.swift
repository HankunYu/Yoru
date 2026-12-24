import Foundation
import Metal
import QuartzCore
import RealityKit

/// Something that fills a drawable's texture and returns once the GPU has finished.
protocol FrameWriter: AnyObject {
    func write(to texture: MTLTexture, time: Double) -> Bool
    /// A line for the readout, if the writer has something to say.
    var status: String? { get }
}

/// Feeds a RealityKit drawable queue from a thread of its own, at a pace of its own, and
/// counts what that costs.
final class PatternRenderer: @unchecked Sendable {
    struct Settings: Sendable {
        var layout: Int32
        var pattern: Int32
        var grid: SIMD2<Float>
        var framesPerSecond: Double
    }

    struct Stats: Sendable {
        var presentedPerSecond = 0.0
        var timeoutsPerSecond = 0.0
        /// Average wait for a drawable, in milliseconds.
        var acquireMilliseconds = 0.0
        /// Average time to write a frame and have the GPU finish it, in milliseconds.
        var renderMilliseconds = 0.0
        /// Frames the writer failed on, a second.
        var failuresPerSecond = 0.0
        var writerStatus: String?
    }

    private let writer: FrameWriter
    private let drawables: TextureResource.DrawableQueue
    private let framesPerSecond: Double
    private let lock = NSLock()
    private var isRunning = false

    init(writer: FrameWriter, drawables: TextureResource.DrawableQueue, framesPerSecond: Double) {
        self.writer = writer
        self.drawables = drawables
        self.framesPerSecond = framesPerSecond
        drawables.allowsNextDrawableTimeout = true
    }

    func start(onStats: @escaping @Sendable (Stats) -> Void) {
        lock.withLock { isRunning = true }
        let thread = Thread { [self] in run(onStats: onStats) }
        thread.name = "PatternRenderer"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() {
        lock.withLock { isRunning = false }
    }

    private func run(onStats: @Sendable (Stats) -> Void) {
        let start = CACurrentMediaTime()
        let interval = 1 / framesPerSecond
        var deadline = start
        var windowStart = start
        var presented = 0, timeouts = 0, failures = 0
        var acquireTotal = 0.0, renderTotal = 0.0

        while lock.withLock({ isRunning }) {
            let now = CACurrentMediaTime()
            if now < deadline {
                Thread.sleep(forTimeInterval: deadline - now)
            }
            // A frame that came late does not make the following ones come early.
            deadline = max(deadline + interval, CACurrentMediaTime())

            let acquireStart = CACurrentMediaTime()
            guard let drawable = try? drawables.nextDrawable() else {
                timeouts += 1
                continue
            }
            let renderStart = CACurrentMediaTime()
            acquireTotal += renderStart - acquireStart

            guard writer.write(to: drawable.texture, time: renderStart - start) else {
                failures += 1
                // Shown all the same: a drawable taken has to be given back.
                drawable.present()
                continue
            }
            drawable.present()
            renderTotal += CACurrentMediaTime() - renderStart
            presented += 1

            let elapsed = CACurrentMediaTime() - windowStart
            if elapsed >= 1 {
                onStats(Stats(
                    presentedPerSecond: Double(presented) / elapsed,
                    timeoutsPerSecond: Double(timeouts) / elapsed,
                    acquireMilliseconds: presented > 0 ? acquireTotal / Double(presented) * 1000 : 0,
                    renderMilliseconds: presented > 0 ? renderTotal / Double(presented) * 1000 : 0,
                    failuresPerSecond: Double(failures) / elapsed,
                    writerStatus: writer.status
                ))
                windowStart = CACurrentMediaTime()
                presented = 0; timeouts = 0; failures = 0; acquireTotal = 0; renderTotal = 0
            }
        }
    }
}

/// The test pattern, drawn with Metal.
final class MetalPatternWriter: FrameWriter {
    private struct Uniforms {
        var time: Float
        var layout: Int32
        var pattern: Int32
        var padding: Int32 = 0
        var grid: SIMD2<Float>
    }

    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let settings: PatternRenderer.Settings
    let status: String? = nil

    init(device: MTLDevice, pixelFormat: MTLPixelFormat, settings: PatternRenderer.Settings) throws {
        guard let commandQueue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else {
            throw ProbeError.metalUnavailable
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "probeVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "probeFragment")
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        self.commandQueue = commandQueue
        self.pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        self.settings = settings
    }

    func write(to texture: MTLTexture, time: Double) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let commands = commandQueue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
        var uniforms = Uniforms(time: Float(time), layout: settings.layout, pattern: settings.pattern, grid: settings.grid)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        commands.commit()
        // The baseline for correctness: hand the drawable over only once it is written.
        commands.waitUntilCompleted()
        return true
    }
}

/// libplacebo on MoltenVK, as mpv's gpu-next uses it, rendering into the drawable's
/// texture imported as its target.
final class PlaceboWriter: FrameWriter {
    private let probe: OpaquePointer
    private let formatName: String

    init(formatName: String) {
        self.probe = placebo_probe_create()
        self.formatName = formatName
    }

    deinit {
        placebo_probe_destroy(probe)
    }

    func write(to texture: MTLTexture, time: Double) -> Bool {
        placebo_probe_render(
            probe, Unmanaged.passUnretained(texture).toOpaque(),
            Int32(texture.width), Int32(texture.height), formatName, time
        )
    }

    var status: String? { String(cString: placebo_probe_status(probe)) }
}

enum ProbeError: Error {
    case metalUnavailable
}
