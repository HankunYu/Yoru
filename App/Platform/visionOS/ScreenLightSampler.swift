import Foundation
import Metal

/// Reads the picture's colors along its edges, one small read in flight at a time. The
/// video output thread never waits for the light or for RealityKit. The host retains the
/// drawable until the read finishes.
final class ScreenLightSampler: @unchecked Sendable {
    /// In the order of the rows the kernel writes.
    enum Edge: Int, CaseIterable {
        case top, bottom, left, right
        var isHorizontal: Bool { self == .top || self == .bottom }
    }

    // 48 = 2 * lcm(12, 8, 3, 2, 1): the centers of 12, 8, 3, 2 and 1 equal parts all fall
    // on this grid, which are the numbers of lamps an edge can have.
    private static let samplesPerEdge = 48

    /// Where the color of a place on an edge is among the samples, from the top left.
    static func index(on edge: Edge, along: Float) -> Int {
        let column = Int((along * Float(samplesPerEdge)).rounded())
        return edge.rawValue * samplesPerEdge + min(samplesPerEdge - 1, max(0, column))
    }

    struct Reading: Sendable {
        /// Linear, as bright as the picture is around the place. See `index(on:along:)`.
        let colors: [SIMD4<Float>]
        /// What `BlackBars` takes.
        let barDepths: [Float]
    }

    private static let linesPerSide = 4

    private let queue: MTLCommandQueue
    private let colorPipeline: MTLComputePipelineState
    private let barPipeline: MTLComputePipelineState
    private let colors: MTLBuffer
    private let barDepths: MTLBuffer
    private let crop: SIMD4<Float>
    private let receive: @MainActor @Sendable (Reading, Double) -> Void
    private let lock = NSLock()
    // Protected by lock. Left, top, right, bottom.
    private var insets = SIMD4<Float>.zero

    init(device: MTLDevice, geometry: PictureGeometry,
         receive: @escaping @MainActor @Sendable (Reading, Double) -> Void) throws {
        let sides = Edge.allCases.count
        guard let queue = device.makeCommandQueue(), let library = device.makeDefaultLibrary(),
              let edges = library.makeFunction(name: "sampleScreenEdges"),
              let bars = library.makeFunction(name: "findBlackBars"),
              let colors = device.makeBuffer(length: Self.samplesPerEdge * sides * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared),
              let barDepths = device.makeBuffer(length: Self.linesPerSide * sides * MemoryLayout<Float>.stride, options: .storageModeShared)
        else { throw CocoaError(.featureUnsupported) }
        self.queue = queue
        self.colors = colors
        self.barDepths = barDepths
        self.receive = receive
        colorPipeline = try device.makeComputePipelineState(function: edges)
        barPipeline = try device.makeComputePipelineState(function: bars)
        let scale = geometry.scale, offset = geometry.leftOffset
        crop = [scale.x, scale.y, offset.x, 1 - scale.y - offset.y]
    }

    /// Has the colors taken from inside these bars, from the next frame on.
    func leaveOut(_ bars: BlackBars) {
        // A little further in, past the blur between a bar and the picture.
        func inset(_ bar: Float) -> Float { bar > 0 ? bar + 0.004 : 0 }
        let x = inset(bars.horizontal), y = inset(bars.vertical)
        lock.withLock { insets = [x, y, x, y] }
    }

    func sample(_ texture: MTLTexture, gain: Float, time: Double, done: @escaping @Sendable () -> Void) {
        guard texture.device === queue.device, let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeComputeCommandEncoder() else {
            done()
            return
        }
        let sides = Edge.allCases.count
        var region = crop
        var insets = lock.withLock { self.insets }
        var gain = gain
        encoder.setTexture(texture, index: 0)
        encoder.setBytes(&region, length: MemoryLayout.size(ofValue: region), index: 0)
        encoder.setBytes(&gain, length: MemoryLayout.size(ofValue: gain), index: 3)
        encoder.setComputePipelineState(colorPipeline)
        encoder.setBuffer(colors, offset: 0, index: 1)
        encoder.setBytes(&insets, length: MemoryLayout.size(ofValue: insets), index: 2)
        encoder.dispatchThreads(.init(width: Self.samplesPerEdge, height: sides, depth: 1),
                                threadsPerThreadgroup: .init(width: 16, height: sides, depth: 1))
        encoder.setComputePipelineState(barPipeline)
        encoder.setBuffer(barDepths, offset: 0, index: 1)
        encoder.dispatchThreads(.init(width: Self.linesPerSide, height: sides, depth: 1),
                                threadsPerThreadgroup: .init(width: Self.linesPerSide, height: sides, depth: 1))
        encoder.endEncoding()
        buffer.addCompletedHandler { [self] result in
            defer { done() }
            guard result.status == .completed else {
                if let error = result.error {
                    Log.player.error("Sampling screen light failed: \(error, privacy: .public)")
                }
                return
            }
            let reading = Reading(colors: Self.array(colors), barDepths: Self.array(barDepths))
            Task { @MainActor [receive] in receive(reading, time) }
        }
        buffer.commit()
    }

    private static func array<T>(_ buffer: MTLBuffer) -> [T] {
        let count = buffer.length / MemoryLayout<T>.stride
        return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: T.self), count: count))
    }
}
