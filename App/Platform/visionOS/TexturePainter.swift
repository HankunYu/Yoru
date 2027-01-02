import Metal
import RealityKit

/// Runs the kernels that draw a scenery's textures, once each.
@MainActor
struct TexturePainter {
    let device: MTLDevice
    let library: MTLLibrary
    let queue: MTLCommandQueue

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { throw CocoaError(.featureUnsupported) }
        self.device = device
        self.library = library
        self.queue = queue
    }

    func pipeline(_ name: String) throws -> MTLComputePipelineState {
        guard let function = library.makeFunction(name: name) else { throw CocoaError(.featureUnsupported) }
        return try device.makeComputePipelineState(function: function)
    }

    /// A texture drawn by the kernel of this name, which gets `kind` in its first buffer and
    /// `source`, if there is one, as its second texture.
    func paint(_ name: String, kind: UInt32 = 0, from source: MTLTexture? = nil, size: SIMD2<Int>, format: MTLPixelFormat,
               hasMipmaps: Bool = true) throws -> TextureResource {
        let levels = hasMipmaps ? Int(log2(Double(size.max()))) + 1 : 1
        let drawing = try LowLevelTexture(descriptor: .init(
            pixelFormat: format, width: size.x, height: size.y, mipmapLevelCount: levels,
            textureUsage: [.shaderRead, .shaderWrite, .renderTarget]
        ))
        guard let buffer = queue.makeCommandBuffer() else { throw CocoaError(.featureUnsupported) }
        let texture = drawing.replace(using: buffer)
        try run(name, kind: kind, from: source, into: texture, by: buffer)
        if hasMipmaps {
            guard let blit = buffer.makeBlitCommandEncoder() else { throw CocoaError(.featureUnsupported) }
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
        }
        buffer.commit()
        return try TextureResource(from: drawing)
    }

    /// A drawing that only another one is made from.
    func sketch(_ name: String, kind: UInt32 = 0, size: SIMD2<Int>, format: MTLPixelFormat) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.x, height: size.y, mipmapped: false)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = queue.makeCommandBuffer() else {
            throw CocoaError(.featureUnsupported)
        }
        try run(name, kind: kind, from: nil, into: texture, by: buffer)
        buffer.commit()
        return texture
    }

    private func run(_ name: String, kind: UInt32, from source: MTLTexture?, into texture: MTLTexture, by buffer: MTLCommandBuffer) throws {
        let pipeline = try pipeline(name)
        guard let encoder = buffer.makeComputeCommandEncoder() else { throw CocoaError(.featureUnsupported) }
        var kind = kind
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture, index: 0)
        encoder.setTexture(source, index: 1)
        encoder.setBytes(&kind, length: MemoryLayout.size(ofValue: kind), index: 0)
        encoder.dispatchThreads(.init(width: texture.width, height: texture.height, depth: 1),
                                threadsPerThreadgroup: .init(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
    }
}
