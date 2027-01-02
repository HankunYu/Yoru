import Metal
import RealityKit

/// A dark hall around the screen, built for the one picture in it and lit by nothing
/// else. What the picture throws on the walls is worked out as for a real flat lamp of
/// its colors, size and place (Gallery.metal), into one small map all surfaces share.
@MainActor
final class Gallery: Scenery {
    let root = Entity()

    private static let cell = 64
    /// What the drawings of the materials are about on average.
    private static let drawingMean: Float = 0.7
    /// How much the unevenness of a surface shows.
    private static let bump: Float = 0.35
    /// The hall with a black picture: enough to tell that it is there.
    private static let base: Float = 0.0006

    // As in Gallery.metal.
    private struct PatchData {
        var origin, across, up, normal, corners: SIMD4<Float>
    }

    private struct SceneData {
        var screen: ScreenData
        var step: SIMD4<Float>
        var base: Float
        var visible: Float
        var throat = GalleryPlan.throatHeight
    }

    private struct Works {
        let queue: MTLCommandQueue
        let pipeline: MTLComputePipelineState
        let patches: MTLBuffer
        let map: LowLevelTexture
    }

    private var works: Works?

    func light(_ colors: [SIMD4<Float>], screen: SceneryScreen, visible: Float) {
        guard let works, let buffer = works.queue.makeCommandBuffer() else { return }
        let map = works.map.replace(using: buffer)
        guard let encoder = buffer.makeComputeCommandEncoder() else { return }
        var scene = SceneData(
            screen: ScreenData(screen),
            step: [GalleryPlan.halfThroat, GalleryPlan.step, GalleryPlan.curb.upperBound, GalleryPlan.curbHeight],
            base: Self.base, visible: visible
        )
        encoder.setComputePipelineState(works.pipeline)
        encoder.setTexture(map, index: 0)
        encoder.setBuffer(works.patches, offset: 0, index: 0)
        encoder.setBytes(&scene, length: MemoryLayout<SceneData>.stride, index: 1)
        encoder.setBytes(colors, length: colors.count * MemoryLayout<SIMD4<Float>>.stride, index: 2)
        var count = UInt32(GalleryPlan.patches.count)
        encoder.setBytes(&count, length: MemoryLayout.size(ofValue: count), index: 3)
        encoder.dispatchThreads(.init(width: map.width, height: map.height, depth: 1),
                                threadsPerThreadgroup: .init(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        buffer.commit()
    }

    func build() async throws {
        let template = try await ShaderGraphMaterial(named: "/Root/Gallery", from: "Materials.usda", in: .main)
        let painter = try TexturePainter()
        let plan = GalleryPlan.patches
        let data = plan.map {
            PatchData(
                origin: SIMD4($0.origin, $0.albedo / Self.drawingMean), across: SIMD4($0.across, 0), up: SIMD4($0.up, 0),
                normal: SIMD4($0.normal, 0), corners: $0.corners
            )
        }
        // Four cells to a row.
        let extent = SIMD2(4, (plan.count + 3) / 4) &* Self.cell
        guard let patches = painter.device.makeBuffer(bytes: data, length: data.count * MemoryLayout<PatchData>.stride) else {
            throw CocoaError(.featureUnsupported)
        }
        let map = try LowLevelTexture(descriptor: .init(
            pixelFormat: .rgba16Float, width: extent.x, height: extent.y, textureUsage: [.shaderRead, .shaderWrite]
        ))
        let mapResource = try await TextureResource(from: map)
        let drawings = try GalleryPlan.Material.allCases.reduce(into: [:]) {
            $0[$1] = try painter.paint("drawMaterial", kind: $1.rawValue, size: SIMD2(repeating: $1.texels), format: .rg8Unorm)
        }
        let mesh = try Meshes.screen()

        for (index, patch) in plan.enumerated() {
            var material = template
            let across = simd_length(patch.across), up = simd_length(patch.up)
            let cell = SIMD2(Float(index % 4), Float(index / 4)) * Float(Self.cell)
            let size = SIMD2<Float>(extent)
            try material.setParameter(name: "Light", value: .textureResource(mapResource))
            if let drawing = drawings[patch.material] {
                try material.setParameter(name: "Drawing", value: .textureResource(drawing))
            }
            try material.setParameter(name: "LightScale", value: .simd2Float(Float(Self.cell - 1) / size))
            try material.setParameter(name: "LightOffset", value: .simd2Float((cell + 0.5) / size))
            // The joints run through from one surface to the next.
            try material.setParameter(name: "DrawingScale", value: .simd2Float(SIMD2(across, up) / patch.material.span))
            try material.setParameter(name: "DrawingOffset", value: .simd2Float(SIMD2(
                simd_dot(patch.origin, patch.across / across), simd_dot(patch.origin, patch.up / up)
            ) / patch.material.span))
            let bump = patch.bump * Self.bump
            try material.setParameter(name: "Bump", value: .float(bump))
            try material.setParameter(name: "Level", value: .float(-bump / 2))
            let entity = ModelEntity(mesh: mesh, materials: [material])
            entity.transform = Transform(
                scale: [across, up, 1],
                rotation: simd_quatf(simd_float3x3(patch.across / across, patch.up / up, patch.normal)),
                translation: patch.origin + (patch.across + patch.up) / 2
            )
            root.addChild(entity)
        }
        works = Works(queue: painter.queue, pipeline: try painter.pipeline("lightGallery"), patches: patches, map: map)
    }
}
