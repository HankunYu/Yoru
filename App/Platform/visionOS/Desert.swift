import Metal
import RealityKit

/// A dry lake bed at night, open to the horizon, with nothing on it but the picture and
/// the light it throws on the ground before the viewer.
///
/// Lit as the hall of `Gallery` is, but the ground is not flat: every texel of the light
/// map has its own place and slant, worked out once.
@MainActor
final class Desert: Scenery {
    let root = Entity()

    /// The ground with a black picture, near by and far off: enough to tell it from the
    /// sky, which is lighter where they meet.
    private static let night = SIMD4<Float>(0.0008, 0.0019, 0, 0)
    /// What the drawings of the ground span, in meters; the first two as in
    /// DesertDrawings.metal.
    private static let mudSpan: Float = 6, dustSpan: Float = 0.8, patchSpan: Float = 53
    /// What the drawings are about on average.
    private static let drawingMean: Float = 0.7
    /// How much of the relief of the mud, the dust and the stones shows; 1 is as it is.
    private static let mudRelief: Float = 1, dustRelief: Float = 0.7, stoneRelief: Float = 0.8

    /// As in DesertDrawings.metal.
    private enum Matter: UInt32 {
        case mud, dust, stone
    }

    /// What the picture is to keep from the ground.
    private static let clearance: Float = 0.2

    // As in Desert.metal.
    private struct SceneData {
        var screen: ScreenData
        var night: SIMD4<Float>
        var stones: UInt32
        var stoneTexels: UInt32
        var visible: Float
    }

    private struct Works {
        let queue: MTLCommandQueue
        let pipeline: MTLComputePipelineState
        let surfels: MTLBuffer
        let stones: [SIMD4<Float>]
        let map: LowLevelTexture
        let toward: LowLevelTexture
    }

    private var works: Works?
    // What does not take its light from the map, and is told how much of it is seen.
    private var distant: [ModelEntity] = []
    private var visible: Float?

    /// A picture that hangs low, for a viewer who lies or tips it down, does not go into
    /// the ground: the ground lies lower.
    func drop(for screen: SceneryScreen) -> Float {
        var drop: Float = 0
        for across in stride(from: Float(-1), through: 1, by: 0.25) {
            for up in stride(from: Float(-1), through: 1, by: 0.25) {
                let point = screen.center + screen.right * across + screen.up * up
                drop = max(drop, DesertPlan.height([point.x, point.z]) + Self.clearance - point.y)
            }
        }
        return drop
    }

    func light(_ colors: [SIMD4<Float>], screen: SceneryScreen, visible: Float) {
        guard let works, let buffer = works.queue.makeCommandBuffer() else { return }
        show(visible)
        let map = works.map.replace(using: buffer), toward = works.toward.replace(using: buffer)
        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        var scene = SceneData(screen: ScreenData(screen), night: Self.night, stones: UInt32(works.stones.count),
                              stoneTexels: UInt32(DesertPlan.stoneTexels), visible: visible)
        encoder.setComputePipelineState(works.pipeline)
        encoder.setTexture(map, index: 0)
        encoder.setTexture(toward, index: 1)
        encoder.setBuffer(works.surfels, offset: 0, index: 0)
        encoder.setBytes(&scene, length: MemoryLayout<SceneData>.stride, index: 1)
        encoder.setBytes(colors, length: colors.count * MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.setBytes(works.stones, length: works.stones.count * MemoryLayout<SIMD4<Float>>.stride, index: 3)
        encoder.dispatchThreads(.init(width: map.width, height: map.height, depth: 1),
                                threadsPerThreadgroup: .init(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        buffer.commit()
    }

    private func show(_ visible: Float) {
        guard visible != self.visible else { return }
        self.visible = visible
        for entity in distant {
            guard var material = entity.model?.materials.first as? ShaderGraphMaterial else { continue }
            try? material.setParameter(name: "Visible", value: .float(visible))
            entity.model?.materials = [material]
        }
    }

    func build() async throws {
        let painter = try TexturePainter()
        let size = DesertPlan.mapSize, extent = SIMD2<Float>(size)
        async let surfels = Task.detached { DesertPlan.surfels() }.value
        async let ground = Task.detached { DesertPlan.groundMesh(mapSize: extent) }.value
        async let stones = Task.detached { DesertPlan.stoneMesh(mapSize: extent) }.value
        async let ridges = Task.detached { DesertPlan.ridgeDistances.indices.map(DesertPlan.ridgeMesh) }.value
        async let sky = Task.detached { (DesertPlan.skyMesh(), DesertPlan.starMesh()) }.value

        let map = try LowLevelTexture(descriptor: .init(
            pixelFormat: .rgba16Float, width: size.x, height: size.y, textureUsage: [.shaderRead, .shaderWrite]
        ))
        let toward = try LowLevelTexture(descriptor: .init(
            pixelFormat: .rg16Float, width: size.x, height: size.y, textureUsage: [.shaderRead, .shaderWrite]
        ))
        let light = try await TextureResource(from: map), slants = try await TextureResource(from: toward)
        let grain = try painter.paint("drawGrain", size: [256, 256], format: .r8Unorm, hasMipmaps: false)

        func matter(_ kind: Matter, texels: Int) throws -> TextureResource {
            let size = SIMD2(repeating: texels)
            let heights = try painter.sketch("drawDesertHeights", kind: kind.rawValue, size: size, format: .rg16Float)
            return try painter.paint("drawDesertRelief", kind: kind.rawValue, from: heights, size: size, format: .rgba8Unorm)
        }

        var soil = try await Self.material("Ground")
        try soil.setParameter(name: "Light", value: .textureResource(light))
        try soil.setParameter(name: "Toward", value: .textureResource(slants))
        // 1.5 mm to a texel, and with the dust 0.8: about what is seen of the ground at
        // one's feet.
        try soil.setParameter(name: "Drawing", value: .textureResource(matter(.mud, texels: 4096)))
        try soil.setParameter(name: "Detail", value: .textureResource(matter(.dust, texels: 1024)))
        try soil.setParameter(name: "Patches", value: .textureResource(
            painter.paint("drawDesertPatches", size: [2048, 2048], format: .r8Unorm)
        ))
        try soil.setParameter(name: "DrawingScale", value: .simd2Float(SIMD2(repeating: 1 / Self.mudSpan)))
        try soil.setParameter(name: "DetailScale", value: .simd2Float(SIMD2(repeating: 1 / Self.dustSpan)))
        try soil.setParameter(name: "PatchScale", value: .simd2Float(SIMD2(repeating: 1 / Self.patchSpan)))
        try soil.setParameter(name: "Mean", value: .float(1 / pow(Self.drawingMean, 3)))
        // The slopes are drawn from 0 to 1 for -1 to 1.
        try soil.setParameter(name: "Relief", value: .float(2 * Self.mudRelief))
        try soil.setParameter(name: "DetailRelief", value: .float(2 * Self.dustRelief))
        try soil.setParameter(name: "Level", value: .simd2Float(SIMD2(repeating: -Self.mudRelief - Self.dustRelief)))
        let soilMesh = await ground
        try add(soilMesh, soil)

        var stone = try await Self.material("Stone")
        try stone.setParameter(name: "Light", value: .textureResource(light))
        try stone.setParameter(name: "Toward", value: .textureResource(slants))
        try stone.setParameter(name: "Drawing", value: .textureResource(matter(.stone, texels: 1024)))
        // Nearly once around each, and a different part for every one.
        try stone.setParameter(name: "DrawingScale", value: .simd2Float(extent / Float(DesertPlan.stoneTexels) * 0.83))
        try stone.setParameter(name: "Mean", value: .float(1 / Self.drawingMean))
        try stone.setParameter(name: "Relief", value: .float(2 * Self.stoneRelief))
        try stone.setParameter(name: "Level", value: .simd2Float(SIMD2(repeating: -Self.stoneRelief)))
        let stoneMesh = await stones
        try add(stoneMesh, stone)

        let far = try await Self.material("Distant")
        func distant(_ image: TextureResource, grainScale: SIMD2<Float>) throws -> ShaderGraphMaterial {
            var material = far
            try material.setParameter(name: "Image", value: .textureResource(image))
            try material.setParameter(name: "Grain", value: .textureResource(grain))
            try material.setParameter(name: "GrainScale", value: .simd2Float(grainScale))
            return material
        }
        let (dome, stars) = await sky
        self.distant.append(try add(dome, distant(
            painter.paint("drawDesertSky", size: [1024, 1024], format: .rgba16Float, hasMipmaps: false), grainScale: [22, 22]
        )))
        let hills = await ridges
        for (index, ridge) in hills.enumerated() {
            self.distant.append(try add(ridge, distant(
                painter.paint("drawDesertRidge", kind: UInt32(index), size: [1024, 128], format: .rgba16Float, hasMipmaps: false),
                grainScale: [7.5, 0.8]
            )))
        }
        var star = try await Self.material("Star")
        try star.setParameter(name: "Dots", value: .textureResource(
            painter.paint("drawDesertStars", size: [32 * DesertPlan.starKinds, 32], format: .r16Float)
        ))
        self.distant.append(try add(stars, star))

        let places = await surfels
        guard let buffer = painter.device.makeBuffer(bytes: places, length: places.count * MemoryLayout<DesertPlan.Surfel>.stride) else {
            throw CocoaError(.featureUnsupported)
        }
        works = Works(
            queue: painter.queue, pipeline: try painter.pipeline("lightDesert"), surfels: buffer,
            stones: DesertPlan.stones.map { SIMD4($0.center, ($0.size.x + $0.size.y + $0.size.z) / 3) }, map: map, toward: toward
        )
    }

    private static func material(_ name: String) async throws -> ShaderGraphMaterial {
        var material = try await ShaderGraphMaterial(named: "/Root/\(name)", from: "Materials.usda", in: .main)
        // The sky and the hills are seen from within.
        material.faceCulling = .none
        return material
    }

    @discardableResult
    private func add(_ mesh: DesertPlan.Mesh, _ material: ShaderGraphMaterial) throws -> ModelEntity {
        var descriptor = MeshDescriptor(name: "desert")
        descriptor.positions = MeshBuffer(mesh.positions)
        descriptor.textureCoordinates = MeshBuffer(mesh.coordinates)
        descriptor.primitives = .triangles(mesh.indices)
        let entity = ModelEntity(mesh: try MeshResource.generate(from: [descriptor]), materials: [material])
        root.addChild(entity)
        return entity
    }
}
