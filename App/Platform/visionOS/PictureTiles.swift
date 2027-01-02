import Foundation
import Metal

/// Reads the picture as a few large tiles: what lights a `Scenery`.
final class PictureTiles: FrameSampler, @unchecked Sendable {
    /// As in PictureLight.h.
    static let columns = 12, rows = 7
    static let count = columns * rows

    let interval = 1.0 / 30

    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let colors: MTLBuffer
    private let crop: SIMD4<Float>
    private let receive: @MainActor @Sendable ([SIMD4<Float>]) -> Void

    init(device: MTLDevice, geometry: PictureGeometry,
         receive: @escaping @MainActor @Sendable ([SIMD4<Float>]) -> Void) throws {
        guard let queue = device.makeCommandQueue(),
              let function = device.makeDefaultLibrary()?.makeFunction(name: "readPictureTiles"),
              let colors = device.makeBuffer(length: Self.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        else { throw CocoaError(.featureUnsupported) }
        self.queue = queue
        self.colors = colors
        self.receive = receive
        pipeline = try device.makeComputePipelineState(function: function)
        crop = geometry.leftCrop
    }

    func sample(_ texture: MTLTexture, gain: Float, time: Double, done: @escaping @Sendable () -> Void) {
        guard texture.device === queue.device, let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeComputeCommandEncoder() else {
            done()
            return
        }
        var crop = crop, gain = gain
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture, index: 0)
        encoder.setBytes(&crop, length: MemoryLayout.size(ofValue: crop), index: 0)
        encoder.setBuffer(colors, offset: 0, index: 1)
        encoder.setBytes(&gain, length: MemoryLayout.size(ofValue: gain), index: 2)
        encoder.dispatchThreads(.init(width: Self.columns, height: Self.rows, depth: 1),
                                threadsPerThreadgroup: .init(width: 4, height: 1, depth: 1))
        encoder.endEncoding()
        buffer.addCompletedHandler { [self] result in
            defer { done() }
            guard result.status == .completed else { return }
            let start = colors.contents().assumingMemoryBound(to: SIMD4<Float>.self)
            let values = Array(UnsafeBufferPointer(start: start, count: Self.count))
            Task { @MainActor [receive] in receive(values) }
        }
        buffer.commit()
    }
}
