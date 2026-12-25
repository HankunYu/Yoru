import RealityKit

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

    /// Part of a sphere seen from its center, for an equirectangular picture spanning
    /// `longitudeSpan` degrees (180 or 360) and all 180 degrees of latitude. The middle of
    /// the picture is straight ahead, at -z.
    static func dome(radius: Float, longitudeSpan: Float, columns: Int = 128, rows: Int = 64) throws -> MeshResource {
        var positions: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []
        for row in 0...rows {
            let v = Float(row) / Float(rows)
            let latitude = (v - 0.5) * .pi
            for column in 0...columns {
                let u = Float(column) / Float(columns)
                let longitude = (u - 0.5) * longitudeSpan * .pi / 180
                positions.append([
                    radius * cos(latitude) * sin(longitude),
                    radius * sin(latitude),
                    -radius * cos(latitude) * cos(longitude),
                ])
                coordinates.append([u, v])
            }
        }
        let stride = UInt32(columns + 1)
        for row in 0..<UInt32(rows) {
            for column in 0..<UInt32(columns) {
                let a = row * stride + column, b = a + 1, c = a + stride, d = c + 1
                indices += [a, b, d, a, d, c]
            }
        }
        var descriptor = MeshDescriptor(name: "dome")
        descriptor.positions = MeshBuffer(positions)
        descriptor.textureCoordinates = MeshBuffer(coordinates)
        descriptor.primitives = .triangles(indices)
        return try MeshResource.generate(from: [descriptor])
    }
}
