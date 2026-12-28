import CoreMotion
import ImageIO
import Metal
import QuartzCore
import UIKit
import UniformTypeIdentifiers
import simd

/// Draws the last finished frame on the layer at the display's pace: flat, or on the
/// projection's surface seen from its middle through a camera that turns.
final class WindowRenderer: NSObject {
    struct Stats {
        var drawn = 0
        var gpuSeconds = 0.0
        var longestInterval = 0.0
    }

    private struct Uniforms {
        var transform: simd_float4x4
        var scale: SIMD2<Float>
        var offset: SIMD2<Float>
        var gain: Float
    }

    let device: MTLDevice
    let layer: CAMetalLayer
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let sampler: MTLSamplerState
    private var pipelines: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var vertices: MTLBuffer?
    private var indices: MTLBuffer?
    private var indexCount = 0
    private var link: CADisplayLink?
    private var lastTick = 0.0
    private let statsLock = NSLock()
    private var stats = Stats()
    private let motion = CMMotionManager()
    /// What stands between the device's attitude and the camera's.
    private enum Basis {
        /// Not taken yet: the next attitude decides.
        case pending
        /// The world's up stays up; only the heading the device had is taken out.
        case level(heading: Float)
        /// The attitude the device had is straight ahead and upright, wherever it pointed.
        case relative(simd_float4x4)
    }

    private var basis = Basis.pending
    private var snapshotName: String?
    private var probeGrid: (columns: Int, rows: Int)?

    // -- set on the main thread
    var textures: FrameTextures?
    /// Nil for a flat picture.
    private(set) var isSurface = false
    private var geometry: PictureGeometry?
    var yaw: Float = 0, pitch: Float = 0
    /// Degrees across the longer side of the view.
    var fieldOfView: Float = 90
    /// Degrees a second the camera turns by itself, for measuring.
    var spin: Float = 0
    var interfaceOrientation = UIInterfaceOrientation.portrait

    init?(layer: CAMetalLayer) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        self.device = device
        self.layer = layer
        self.queue = queue
        self.library = library
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: descriptor)!
        super.init()
        layer.device = device
        // So that a drawn frame can be copied out and looked at from the Mac.
        layer.framebufferOnly = false
        setExtendedRange(false)
    }

    /// The layer in sRGB, or in linear values that go above white, in sRGB's primaries or
    /// Display P3's.
    func setExtendedRange(_ isExtended: Bool, isWide: Bool = false) {
        layer.pixelFormat = isExtended ? .rgba16Float : .bgra8Unorm_srgb
        let space = isExtended ? (isWide ? CGColorSpace.extendedLinearDisplayP3 : CGColorSpace.extendedLinearSRGB) : CGColorSpace.sRGB
        layer.colorspace = CGColorSpace(name: space)
        // The flag is the request up to iOS 25; from iOS 26 a layer states the range it
        // prefers and how far above white its drawables go (as the app's MetalLayer does).
        layer.wantsExtendedDynamicRangeContent = isExtended
        if #available(iOS 26, *) {
            let headroom = min(UIScreen.main.potentialEDRHeadroom, 8)
            layer.preferredDynamicRange = isExtended ? .high : .standard
            layer.contentsHeadroom = isExtended && headroom > 1 ? headroom : 0
        }
    }

    /// What is drawn: the surface of a projection or a flat screen, and the eye's part
    /// of the frame.
    func show(_ presentation: Presentation, geometry: PictureGeometry) {
        self.geometry = geometry
        var mesh = SurfaceMesh(presentation.projection, eyeAspect: geometry.eyeAspect, radius: 1)
        isSurface = mesh != nil
        if mesh == nil {
            var quad = SurfaceMesh.equirectangular(.full, radius: 1)
            quad.positions = [[-1, -1, 0], [1, -1, 0], [-1, 1, 0], [1, 1, 0]]
            quad.coordinates = [[0, 0], [1, 0], [0, 1], [1, 1]]
            quad.indices = [0, 1, 2, 2, 1, 3]
            mesh = quad
        }
        guard let mesh else { return }
        var packed: [Float] = []
        packed.reserveCapacity(mesh.positions.count * 5)
        for (position, coordinate) in zip(mesh.positions, mesh.coordinates) {
            packed += [position.x, position.y, position.z, coordinate.x, coordinate.y]
        }
        vertices = device.makeBuffer(bytes: packed, length: packed.count * MemoryLayout<Float>.stride)
        indices = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt32>.stride)
        indexCount = mesh.indices.count
    }

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    func takeStats() -> Stats {
        statsLock.withLock {
            defer { stats = Stats() }
            return stats
        }
    }

    /// Copies the next drawn frame into Documents under this name (8-bit layer only).
    func snapshot(named name: String) {
        snapshotName = name
    }

    /// Reads the next frame as mpv wrote it and prints the middle of each cell of a grid:
    /// the texture's own values, bytes for the 8-bit one.
    func probe(columns: Int, rows: Int) {
        probeGrid = (columns, rows)
    }

    // MARK: - The device's attitude

    var followsDevice: Bool { motion.isDeviceMotionActive }
    /// Whether a drag may tilt the view: not while the world's up is kept.
    var canTilt: Bool {
        guard followsDevice else { return true }
        if case .relative = basis { return true }
        return false
    }

    /// Follows the device with the world's up kept, or stops and stays where the view is.
    func setFollowsDevice(_ follows: Bool) {
        if follows, motion.isDeviceMotionAvailable {
            basis = .pending
            pitch = 0
            guard !motion.isDeviceMotionActive else { return }
            motion.deviceMotionUpdateInterval = 1.0 / 120
            motion.startDeviceMotionUpdates(using: .xArbitraryZVertical)
        } else {
            // The drag's angles take over what was seen, less the roll.
            let ahead = cameraRotation() * SIMD4<Float>(0, 0, -1, 0)
            motion.stopDeviceMotionUpdates()
            yaw = atan2(-ahead.x, -ahead.z)
            pitch = asin(max(-1, min(1, ahead.y)))
        }
    }

    /// Where the device points now becomes straight ahead and upright, lying down
    /// included.
    func centerHere() {
        yaw = 0
        pitch = 0
        guard let attitude = deviceAttitude() else { return }
        basis = .relative(attitude.transpose)
    }

    /// The device's attitude as a camera's turn in a world whose y is up, the screen's own
    /// turn on the device included.
    private func deviceAttitude() -> simd_float4x4? {
        guard let attitude = motion.deviceMotion?.attitude.quaternion else { return nil }
        // The device's axes in a frame whose z is up, to one whose y is up.
        let upright = rotation(-.pi / 2, axis: [1, 0, 0])
        let device = simd_float4x4(simd_quatf(ix: Float(attitude.x), iy: Float(attitude.y), iz: Float(attitude.z), r: Float(attitude.w)))
        // The screen's own turn on the device.
        let turned: Float = switch interfaceOrientation {
        case .landscapeRight: -.pi / 2
        case .landscapeLeft: .pi / 2
        case .portraitUpsideDown: .pi
        default: 0
        }
        return upright * device * rotation(turned, axis: [0, 0, 1])
    }

    /// The camera's turn in the world: -z ahead, +y up.
    private func cameraRotation() -> simd_float4x4 {
        let dragged = rotation(yaw, axis: [0, 1, 0]) * rotation(pitch, axis: [1, 0, 0])
        guard let attitude = deviceAttitude() else { return dragged }
        if case .pending = basis {
            let ahead = attitude * SIMD4<Float>(0, 0, -1, 0)
            // Pointing at the sky or the floor there is no heading to take: the attitude
            // as a whole is the start then.
            basis = abs(ahead.y) > 0.9 ? .relative(attitude.transpose) : .level(heading: atan2(ahead.x, -ahead.z))
        }
        switch basis {
        case .pending: return dragged
        case .level(let heading): return dragged * rotation(heading, axis: [0, 1, 0]) * attitude
        case .relative(let start): return dragged * start * attitude
        }
    }

    private func rotation(_ angle: Float, axis: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: angle, axis: axis))
    }

    private func transform(viewAspect: Float) -> simd_float4x4 {
        guard isSurface else {
            // The eye's picture, fitted into the view.
            let aspect = geometry?.eyeAspect ?? 1
            let scale: SIMD3<Float> = aspect >= viewAspect ? [1, viewAspect / aspect, 1] : [aspect / viewAspect, 1, 1]
            return simd_float4x4(diagonal: SIMD4(scale, 1))
        }
        let across = fieldOfView * .pi / 180
        let vertical = viewAspect >= 1 ? 2 * atan(tan(across / 2) / viewAspect) : across
        let near: Float = 0.05, far: Float = 10
        let y = 1 / tan(vertical / 2), x = y / viewAspect
        let projection = simd_float4x4(columns: (
            [x, 0, 0, 0], [0, y, 0, 0], [0, 0, far / (near - far), -1], [0, 0, near * far / (near - far), 0]
        ))
        return projection * cameraRotation().transpose
    }

    // MARK: - Drawing

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        let interval = lastTick > 0 ? now - lastTick : 0
        lastTick = now
        yaw += spin * .pi / 180 * Float(interval)
        let size = layer.drawableSize
        guard size.width > 0, size.height > 0, let drawable = layer.nextDrawable(),
              let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        // Taken only now: from here on the command buffer is committed, and its end
        // gives the frame back.
        let read = textures?.beginRead()
        if let read, let geometry, let vertices, let indices, let pipeline = pipeline(for: layer.pixelFormat) {
            var uniforms = Uniforms(
                transform: transform(viewAspect: Float(size.width / size.height)),
                scale: geometry.scale, offset: geometry.leftOffset, gain: 1
            )
            encoder.setRenderPipelineState(pipeline)
            encoder.setCullMode(.none)
            encoder.setVertexBuffer(vertices, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentTexture(read.texture, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawIndexedPrimitives(type: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indices, indexBufferOffset: 0)
        }
        encoder.endEncoding()

        if let grid = probeGrid, let read, let taken = copyOut(read.texture, with: commands) {
            probeGrid = nil
            commands.addCompletedHandler { _ in Self.report(taken, columns: grid.columns, rows: grid.rows) }
        }
        var copy: MTLTexture?
        if let name = snapshotName, layer.pixelFormat == .bgra8Unorm_srgb {
            snapshotName = nil
            copy = copyOut(drawable.texture, with: commands)
            let taken = copy
            commands.addCompletedHandler { _ in
                if let taken { Self.write(taken, named: name) }
            }
        }
        let textures = textures
        commands.addCompletedHandler { [weak self] buffer in
            if let read { textures?.endRead(index: read.index, generation: read.generation) }
            guard let self else { return }
            self.statsLock.withLock {
                self.stats.drawn += 1
                self.stats.gpuSeconds += buffer.gpuEndTime - buffer.gpuStartTime
                self.stats.longestInterval = max(self.stats.longestInterval, interval)
            }
        }
        commands.present(drawable)
        commands.commit()
    }

    private func pipeline(for format: MTLPixelFormat) -> MTLRenderPipelineState? {
        if let pipeline = pipelines[format] { return pipeline }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "surfaceVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "surfaceFragment")
        descriptor.colorAttachments[0].pixelFormat = format
        let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
        pipelines[format] = pipeline
        return pipeline
    }

    private func copyOut(_ texture: MTLTexture, with commands: MTLCommandBuffer) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: texture.pixelFormat, width: texture.width, height: texture.height, mipmapped: false
        )
        descriptor.storageMode = .shared
        guard let copy = device.makeTexture(descriptor: descriptor), let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: texture, to: copy)
        blit.endEncoding()
        return copy
    }

    private static func report(_ texture: MTLTexture, columns: Int, rows: Int) {
        let side = 8
        let isFloat = texture.pixelFormat == .rgba16Float
        for row in 0..<rows {
            for column in 0..<columns {
                let x = (2 * column + 1) * texture.width / (2 * columns) - side / 2
                let y = (2 * row + 1) * texture.height / (2 * rows) - side / 2
                let region = MTLRegionMake2D(x, y, side, side)
                var sum = SIMD3<Double>(repeating: 0)
                if isFloat {
                    var values = [Float16](repeating: 0, count: side * side * 4)
                    texture.getBytes(&values, bytesPerRow: side * 8, from: region, mipmapLevel: 0)
                    for pixel in 0..<side * side {
                        sum += SIMD3(Double(values[pixel * 4]), Double(values[pixel * 4 + 1]), Double(values[pixel * 4 + 2]))
                    }
                } else {
                    var values = [UInt8](repeating: 0, count: side * side * 4)
                    texture.getBytes(&values, bytesPerRow: side * 4, from: region, mipmapLevel: 0)
                    for pixel in 0..<side * side {
                        sum += SIMD3(Double(values[pixel * 4 + 2]), Double(values[pixel * 4 + 1]), Double(values[pixel * 4]))
                    }
                }
                sum /= Double(side * side)
                print(String(format: "PROBE %d %d %.4f %.4f %.4f", row, column, sum.x, sum.y, sum.z))
            }
        }
    }

    private static func write(_ texture: MTLTexture, named name: String) {
        let rowBytes = texture.width * 4
        var bytes = [UInt8](repeating: 0, count: rowBytes * texture.height)
        texture.getBytes(&bytes, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(
                  width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                  decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { return }
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        print("MagicWindow: wrote \(name)")
    }
}
