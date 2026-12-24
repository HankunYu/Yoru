import Foundation
import Metal
import QuartzCore
import RealityKit

/// Draws the test pattern into a RealityKit drawable queue from a thread of its own, at a
/// pace of its own, and counts what that costs.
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
        /// Average time from commit to the GPU finishing, in milliseconds.
        var renderMilliseconds = 0.0
    }

    private struct Uniforms {
        var time: Float
        var layout: Int32
        var pattern: Int32
        var padding: Int32 = 0
        var grid: SIMD2<Float>
    }

    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let drawables: TextureResource.DrawableQueue
    private let settings: Settings
    private let lock = NSLock()
    private var isRunning = false

    init(device: MTLDevice, drawables: TextureResource.DrawableQueue, pixelFormat: MTLPixelFormat, settings: Settings) throws {
        guard let commandQueue = device.makeCommandQueue(), let library = device.makeDefaultLibrary() else {
            throw ProbeError.metalUnavailable
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "probeVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "probeFragment")
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        self.commandQueue = commandQueue
        self.pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        self.drawables = drawables
        self.settings = settings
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
        let interval = 1 / settings.framesPerSecond
        var deadline = start
        var windowStart = start
        var presented = 0, timeouts = 0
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

            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = drawable.texture
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let commands = commandQueue.makeCommandBuffer(),
                  let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { continue }
            var uniforms = Uniforms(
                time: Float(renderStart - start), layout: settings.layout,
                pattern: settings.pattern, grid: settings.grid
            )
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            commands.commit()
            // The baseline for correctness: hand the drawable over only once it is written.
            commands.waitUntilCompleted()
            drawable.present()
            renderTotal += CACurrentMediaTime() - renderStart
            presented += 1

            let elapsed = CACurrentMediaTime() - windowStart
            if elapsed >= 1 {
                onStats(Stats(
                    presentedPerSecond: Double(presented) / elapsed,
                    timeoutsPerSecond: Double(timeouts) / elapsed,
                    acquireMilliseconds: presented > 0 ? acquireTotal / Double(presented) * 1000 : 0,
                    renderMilliseconds: presented > 0 ? renderTotal / Double(presented) * 1000 : 0
                ))
                windowStart = CACurrentMediaTime()
                presented = 0; timeouts = 0; acquireTotal = 0; renderTotal = 0
            }
        }
    }
}

enum ProbeError: Error {
    case metalUnavailable
}
