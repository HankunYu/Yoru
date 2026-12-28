import Metal
import QuartzCore
import UIKit
import simd

/// Draws the last frame mpv finished on a projection's surface, seen from its middle
/// through a camera the user turns: a picture made to surround the viewer, looked at as
/// through a window. One eye of a stereo pair is shown.
///
/// It draws at the display's pace and only when there is something new to show: another
/// frame, another view, another size.
@MainActor
final class SurfaceRenderer {
    /// The widest and the narrowest the view gets, in degrees across its longer side.
    static let fieldOfViewRange: ClosedRange<Float> = 30...120
    static let defaultFieldOfView: Float = 90

    private struct Uniforms {
        var transform: simd_float4x4
        var scale: SIMD2<Float>
        var offset: SIMD2<Float>
    }

    let device: MTLDevice
    private let layer: CAMetalLayer
    private let queue: MTLCommandQueue
    private let library: MTLLibrary
    private let sampler: MTLSamplerState
    private var pipelines: [MTLPixelFormat: MTLRenderPipelineState] = [:]
    private var vertices: MTLBuffer?
    private var indices: MTLBuffer?
    private var indexCount = 0
    private var geometry: PictureGeometry?
    private var shown: (projection: Projection, eyeAspect: Float)?
    /// The file's own turn of its sphere.
    private var surfaceTurn = matrix_identity_float4x4
    private var link: CADisplayLink?
    private var isDirty = true
    private var drawnSerial: UInt64?
    private var layerFormat: FrameTargetFormat?

    var textures: FrameTextures? {
        didSet { isDirty = true }
    }
    /// The camera's turn to the left and upwards, in radians.
    private(set) var yaw: Float = 0
    private(set) var pitch: Float = 0
    private(set) var fieldOfView = SurfaceRenderer.defaultFieldOfView
    /// How far above white the screen the layer is on can go.
    var screenHeadroom: CGFloat = 1 {
        didSet { if screenHeadroom != oldValue { layerFormat = nil } }
    }

    init?(layer: CAMetalLayer) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLSamplerDescriptor()
        descriptor.minFilter = .linear
        descriptor.magFilter = .linear
        descriptor.sAddressMode = .clampToEdge
        descriptor.tAddressMode = .clampToEdge
        guard let sampler = device.makeSamplerState(descriptor: descriptor) else { return nil }
        self.device = device
        self.layer = layer
        self.queue = queue
        self.library = library
        self.sampler = sampler
        layer.device = device
        layer.framebufferOnly = true
    }

    // MARK: - What is drawn

    /// The surface of a projection and the eye's part of the frame. A flat picture has
    /// no surface, and nothing is drawn for it.
    func show(_ presentation: Presentation, geometry: PictureGeometry) {
        self.geometry = geometry
        surfaceTurn = simd_float4x4(presentation.pose?.surfaceTurn ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1))
        isDirty = true
        // The mesh is made anew only for another surface.
        if let shown, shown.projection == presentation.projection, shown.eyeAspect == geometry.eyeAspect { return }
        shown = (presentation.projection, geometry.eyeAspect)
        guard let mesh = SurfaceMesh(presentation.projection, eyeAspect: geometry.eyeAspect, radius: 1) else {
            vertices = nil
            indices = nil
            indexCount = 0
            return
        }
        var packed: [Float] = []
        packed.reserveCapacity(mesh.positions.count * 5)
        for (position, coordinate) in zip(mesh.positions, mesh.coordinates) {
            packed += [position.x, position.y, position.z, coordinate.x, coordinate.y]
        }
        vertices = device.makeBuffer(bytes: packed, length: packed.count * MemoryLayout<Float>.stride)
        indices = device.makeBuffer(bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt32>.stride)
        indexCount = mesh.indices.count
    }

    // MARK: - The view

    /// Turns the camera so that the picture follows a finger moved by `points` on a view
    /// whose longer side is `extent` points.
    func drag(by points: CGPoint, extent: CGFloat) {
        guard extent > 0 else { return }
        let perPoint = fieldOfView * .pi / 180 / Float(extent)
        yaw += Float(points.x) * perPoint
        pitch = min(.pi / 2, max(-.pi / 2, pitch + Float(points.y) * perPoint))
        isDirty = true
    }

    func setFieldOfView(_ degrees: Float) {
        fieldOfView = min(Self.fieldOfViewRange.upperBound, max(Self.fieldOfViewRange.lowerBound, degrees))
        isDirty = true
    }

    /// Straight ahead again, as wide as at first.
    func resetView() {
        yaw = 0
        pitch = 0
        fieldOfView = Self.defaultFieldOfView
        isDirty = true
    }

    /// The layer has another size.
    func layerResized() {
        isDirty = true
    }

    // MARK: - Running

    /// Draws while running. Not in the background, where the system takes the GPU away.
    var isRunning: Bool {
        get { link != nil }
        set {
            guard newValue != isRunning else { return }
            if newValue {
                let link = CADisplayLink(target: DisplayLinkTarget { [weak self] in self?.tick() }, selector: #selector(DisplayLinkTarget.fire))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
                link.add(to: .main, forMode: .common)
                self.link = link
                isDirty = true
            } else {
                link?.invalidate()
                link = nil
            }
        }
    }

    private func tick() {
        guard let textures, let geometry, let vertices, let indices else { return }
        let size = layer.drawableSize
        guard size.width > 1, size.height > 1, let reading = textures.beginRead() else { return }
        // From here on the frame is given back on every way out: by the command
        // buffer's end once it is committed, at once before that.
        guard isDirty || reading.serial != drawnSerial else {
            textures.endRead(reading)
            return
        }
        if reading.format != layerFormat { apply(reading.format) }
        guard let pipeline = pipeline(for: layer.pixelFormat), let drawable = layer.nextDrawable(),
              let commands = queue.makeCommandBuffer() else {
            textures.endRead(reading)
            return
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else {
            textures.endRead(reading)
            return
        }
        var uniforms = Uniforms(
            transform: transform(viewAspect: Float(size.width / size.height)),
            scale: geometry.scale, offset: geometry.leftOffset
        )
        encoder.setRenderPipelineState(pipeline)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(vertices, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentTexture(reading.texture, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: indexCount, indexType: .uint32, indexBuffer: indices, indexBufferOffset: 0
        )
        encoder.endEncoding()
        commands.addCompletedHandler { _ in textures.endRead(reading) }
        commands.present(drawable)
        commands.commit()
        isDirty = false
        drawnSerial = reading.serial
    }

    /// The layer as the frames are: sRGB in 8 bits, or linear values that go above
    /// white, in Display P3's primaries (mpv is told the same, `SurfaceOutput`).
    private func apply(_ format: FrameTargetFormat) {
        layerFormat = format
        let isExtended = format.isExtendedRange
        layer.pixelFormat = format.pixelFormat
        layer.colorspace = CGColorSpace(name: isExtended ? CGColorSpace.extendedLinearDisplayP3 : CGColorSpace.sRGB)
        // The flag is the request up to iOS 25. From iOS 26 a layer states the dynamic
        // range it prefers and how much headroom its drawables use.
        layer.wantsExtendedDynamicRangeContent = isExtended
        if #available(iOS 26, *) {
            layer.preferredDynamicRange = isExtended ? .high : .standard
            layer.contentsHeadroom = isExtended ? CGFloat(format.headroom) : 0
        }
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

    /// From the surface's own space to the screen: the file's turn of its sphere, the
    /// camera's turn (-z ahead, +y up) and a perspective as wide as `fieldOfView` across
    /// the longer side.
    private func transform(viewAspect: Float) -> simd_float4x4 {
        let across = fieldOfView * .pi / 180
        let vertical = viewAspect >= 1 ? 2 * atan(tan(across / 2) / viewAspect) : across
        let near: Float = 0.05, far: Float = 10
        let y = 1 / tan(vertical / 2), x = y / viewAspect
        let projection = simd_float4x4(columns: (
            [x, 0, 0, 0], [0, y, 0, 0], [0, 0, far / (near - far), -1], [0, 0, near * far / (near - far), 0]
        ))
        let camera = simd_float4x4(simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: pitch, axis: [1, 0, 0]))
        return projection * camera.transpose * surfaceTurn
    }
}

/// A display link keeps what it calls alive; this stands between it and the renderer.
private final class DisplayLinkTarget {
    private let action: @MainActor () -> Void

    init(action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @MainActor @objc func fire() {
        action()
    }
}
