import Foundation
import simd

/// The surface a projection's picture is drawn on, seen from its middle: where each
/// point of one eye's picture lies around the viewer. Straight ahead is -z, right +x and
/// up +y; texture coordinates run from the bottom left of the eye's picture.
struct SurfaceMesh: Equatable, Sendable {
    var positions: [SIMD3<Float>] = []
    var coordinates: [SIMD2<Float>] = []
    var indices: [UInt32] = []

    /// The surface for a projection, or nil for a flat one, which is a screen.
    ///
    /// - Parameter eyeAspect: Width over height of one eye's picture; a fisheye's circle
    ///   lies in the middle of it and touches its nearer edges.
    init?(_ projection: Projection, eyeAspect: Float, radius: Float) {
        switch projection {
        case .flat: return nil
        case .equirectangular(let region): self = .equirectangular(region, radius: radius)
        case .fisheye(let fieldOfView): self = .fisheye(fieldOfView: fieldOfView, eyeAspect: eyeAspect, radius: radius)
        case .cubemap(let faces, let inset): self = .cubemap(faces, inset: inset, radius: radius)
        }
    }

    private init() {}

    /// Part of a sphere for an equirectangular picture of that part.
    static func equirectangular(_ region: SphereRegion, radius: Float) -> SurfaceMesh {
        // About three degrees a step, as the whole sphere had.
        let columns = max(8, Int((128 * (1 - region.left - region.right)).rounded(.up)))
        let rows = max(4, Int((64 * (1 - region.top - region.bottom)).rounded(.up)))
        var mesh = SurfaceMesh()
        for row in 0...rows {
            let v = Double(row) / Double(rows)
            // Down from the top of the whole picture.
            let down = region.top + (1 - v) * (1 - region.top - region.bottom)
            let latitude = (0.5 - down) * .pi
            for column in 0...columns {
                let u = Double(column) / Double(columns)
                let across = region.left + u * (1 - region.left - region.right)
                let longitude = (across - 0.5) * 2 * .pi
                mesh.positions.append(radius * SIMD3(
                    Float(cos(latitude) * sin(longitude)), Float(sin(latitude)), Float(-cos(latitude) * cos(longitude))
                ))
                mesh.coordinates.append([Float(u), Float(v)])
            }
        }
        mesh.addGrid(columns: columns, rows: rows, from: 0)
        return mesh
    }

    /// A cap of a sphere about straight ahead for one fisheye circle: the angle from the
    /// axis grows evenly from the circle's middle to its rim, where it is half the field
    /// of view.
    static func fisheye(fieldOfView: Double, eyeAspect: Float, radius: Float, rings: Int = 48, spokes: Int = 96) -> SurfaceMesh {
        let rim = fieldOfView / 2 * .pi / 180
        // The circle's radius in the picture, which need not be square.
        let reach = SIMD2<Double>(Double(min(1, 1 / eyeAspect)) / 2, Double(min(1, eyeAspect)) / 2)
        var mesh = SurfaceMesh()
        for spoke in 0...spokes {
            let around = Double(spoke) / Double(spokes) * 2 * .pi
            for ring in 0...rings {
                let part = Double(ring) / Double(rings)
                let angle = part * rim
                mesh.positions.append(radius * SIMD3(
                    Float(sin(angle) * cos(around)), Float(sin(angle) * sin(around)), Float(-cos(angle))
                ))
                mesh.coordinates.append([Float(0.5 + reach.x * part * cos(around)), Float(0.5 + reach.y * part * sin(around))])
            }
        }
        mesh.addGrid(columns: rings, rows: spokes, from: 0)
        return mesh
    }

    /// Where a point of a cube's face looks, by the face's place in the frame: `across`
    /// and `down` run from -1 to 1 over the face as it lies there, and the result is to
    /// the right, down and ahead. Checked against what FFmpeg's `v360` writes for
    /// `c3x2`, for `c3x2` with `out_forder=rludfb:out_frot=002200` (Google's layout 0)
    /// and for `eac`.
    static func cubeDirection(_ faces: CubeFaces, column: Int, row: Int, across a: Double, down b: Double) -> SIMD3<Double> {
        switch (faces, row, column) {
        case (.standard, 0, 0), (.turned, 0, 0): [1, b, -a]
        case (.standard, 0, 1), (.turned, 0, 1): [-1, b, a]
        case (.standard, 0, 2): [-a, -1, -b]
        case (.turned, 0, 2): [a, -1, b]
        case (.standard, 1, 0): [-a, 1, b]
        case (.turned, 1, 0): [a, 1, -b]
        case (.standard, 1, 1), (.turned, 1, 1): [a, b, 1]
        case (.standard, _, _), (.turned, _, _): [-a, b, -1]
        case (.equiAngular, 0, 0): [-1, b, a]
        case (.equiAngular, 0, 1): [a, b, 1]
        case (.equiAngular, 0, 2): [1, b, -a]
        case (.equiAngular, 1, 0): [-b, 1, -a]
        case (.equiAngular, 1, 1): [-b, -a, -1]
        case (.equiAngular, _, _): [-b, -1, a]
        }
    }

    /// The six faces of a cube, three across and two down in the picture, each drawn out
    /// onto the sphere so that every projection stands at one distance.
    ///
    /// - Parameter inset: The part of a face's width left unused at each of its edges.
    static func cubemap(_ faces: CubeFaces, inset: Double, radius: Float, steps: Int = 24) -> SurfaceMesh {
        var mesh = SurfaceMesh()
        for row in 0..<2 {
            for column in 0..<3 {
                let start = UInt32(mesh.positions.count)
                for line in 0...steps {
                    for step in 0...steps {
                        let s = Double(step) / Double(steps), t = Double(line) / Double(steps)
                        var across = 2 * s - 1, down = 2 * t - 1
                        if faces == .equiAngular {
                            // Evenly by angle: 45 degrees to either side of the face's middle.
                            across = tan(across * .pi / 4)
                            down = tan(down * .pi / 4)
                        }
                        let direction = simd_normalize(cubeDirection(faces, column: column, row: row, across: across, down: down))
                        mesh.positions.append(radius * SIMD3(Float(direction.x), Float(-direction.y), Float(-direction.z)))
                        let u = (Double(column) + inset + s * (1 - 2 * inset)) / 3
                        let fromTop = (Double(row) + inset + t * (1 - 2 * inset)) / 2
                        mesh.coordinates.append([Float(u), Float(1 - fromTop)])
                    }
                }
                mesh.addGrid(columns: steps, rows: steps, from: start)
            }
        }
        return mesh
    }

    /// Triangles over a grid of `rows + 1` lines of `columns + 1` points, each turned to
    /// face the middle whichever way the grid runs.
    private mutating func addGrid(columns: Int, rows: Int, from start: UInt32) {
        let stride = UInt32(columns + 1)
        for row in 0..<UInt32(rows) {
            for column in 0..<UInt32(columns) {
                let a = start + row * stride + column, b = a + 1, c = a + stride, d = c + 1
                for triangle in [[a, b, d], [a, d, c]] {
                    let p = triangle.map { positions[Int($0)] }
                    let normal = simd_cross(p[1] - p[0], p[2] - p[0])
                    let center = (p[0] + p[1] + p[2]) / 3
                    // A triangle with no area (at a pole, at a fisheye's middle) is left out.
                    let reach = simd_length_squared(center)
                    guard simd_length_squared(normal) > 1e-10 * reach * reach else { continue }
                    indices += simd_dot(normal, center) < 0 ? triangle : [triangle[0], triangle[2], triangle[1]]
                }
            }
        }
    }
}

extension SpherePose {
    /// The file's turn of its sphere as a turn of the surface: yaw brings what is ahead
    /// to the right, pitch brings it up, roll tips it to the right, applied roll first.
    var surfaceTurn: simd_quatf {
        func turn(_ degrees: Double, _ axis: SIMD3<Float>) -> simd_quatf {
            simd_quatf(angle: Float(degrees * .pi / 180), axis: axis)
        }
        return turn(-yaw, [0, 1, 0]) * turn(pitch, [1, 0, 0]) * turn(-roll, [0, 0, 1])
    }
}
