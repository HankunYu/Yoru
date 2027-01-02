import RealityKit

extension PictureGeometry {
    /// Where the left eye's picture is in the texture as Metal counts it, from the top
    /// left: the scale, then the offset.
    var leftCrop: SIMD4<Float> { [scale.x, scale.y, leftOffset.x, 1 - scale.y - leftOffset.y] }
}

enum Meshes {
    /// A flat screen one unit wide and high facing +z, centered on the origin; scaled to
    /// the picture's shape by whoever shows it. Texture coordinates run from the bottom
    /// left, as USD has them.
    static func screen() throws -> MeshResource {
        var descriptor = MeshDescriptor(name: "screen")
        descriptor.positions = MeshBuffer([[-0.5, -0.5, 0], [0.5, -0.5, 0], [0.5, 0.5, 0], [-0.5, 0.5, 0]])
        descriptor.textureCoordinates = MeshBuffer([[0, 0], [1, 0], [1, 1], [0, 1]] as [SIMD2<Float>])
        descriptor.primitives = .triangles([0, 1, 2, 0, 2, 3])
        return try MeshResource.generate(from: [descriptor])
    }

    /// The surface around the viewer for a projection that has one.
    static func surface(_ projection: Projection, eyeAspect: Float, radius: Float) throws -> MeshResource? {
        guard let mesh = SurfaceMesh(projection, eyeAspect: eyeAspect, radius: radius) else { return nil }
        var descriptor = MeshDescriptor(name: "surface")
        descriptor.positions = MeshBuffer(mesh.positions)
        descriptor.textureCoordinates = MeshBuffer(mesh.coordinates)
        descriptor.primitives = .triangles(mesh.indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
