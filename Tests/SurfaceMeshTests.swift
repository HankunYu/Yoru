import simd
import Testing
@testable import Yoru

/// Where the points of a picture come to lie around the viewer: ahead is -z, right +x,
/// up +y, and texture coordinates run from the bottom left.
struct SurfaceMeshTests {
    /// The direction of the mesh's point nearest to a place in the picture.
    private static func direction(in mesh: SurfaceMesh, atU u: Float, v: Float) -> SIMD3<Float> {
        let index = mesh.coordinates.indices.min {
            simd_distance_squared(mesh.coordinates[$0], [u, v]) < simd_distance_squared(mesh.coordinates[$1], [u, v])
        }!
        return simd_normalize(mesh.positions[index])
    }

    private static func isNear(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Bool {
        simd_distance(a, b) < 0.02
    }

    @Test func aWholeSphereHasItsMiddleAheadAndItsEdgesBehind() {
        let mesh = SurfaceMesh.equirectangular(.full, radius: 10)
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 0.5), [0, 0, -1]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.75, v: 0.5), [1, 0, 0]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0, v: 0.5), [0, 0, 1]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 1), [0, 1, 0]))
        #expect(simd_length(mesh.positions[0]) == 10)
    }

    @Test func theFrontHalfReachesFromLeftToRight() {
        let mesh = SurfaceMesh.equirectangular(.frontHalf, radius: 1)
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0, v: 0.5), [-1, 0, 0]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 0.5), [0, 0, -1]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 1, v: 0.5), [1, 0, 0]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 0), [0, -1, 0]))
    }

    @Test func aPartOfTheSphereStaysWhereItWasCutFrom() {
        // The quarter to the right of straight ahead, and the upper half of it.
        let mesh = SurfaceMesh.equirectangular(SphereRegion(left: 0.5, top: 0, right: 0.25, bottom: 0.5), radius: 1)
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0, v: 0), [0, 0, -1]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 1, v: 0), [1, 0, 0]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 1), [0, 1, 0]))
    }

    @Test func aFisheyeOfAHalfSphereHasItsRimToTheSides() {
        let mesh = SurfaceMesh.fisheye(fieldOfView: 180, eyeAspect: 1, radius: 1)
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 0.5), [0, 0, -1]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 1, v: 0.5), [1, 0, 0]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 1), [0, 1, 0]))
        // Evenly by angle: halfway to the rim is 45 degrees off the axis.
        let half = Float(0.5).squareRoot()
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.75, v: 0.5), [half, 0, -half]))
    }

    @Test func aWiderFisheyeReachesBehindTheViewer() {
        let mesh = SurfaceMesh.fisheye(fieldOfView: 220, eyeAspect: 1, radius: 1)
        let rim = Self.direction(in: mesh, atU: 1, v: 0.5)
        #expect(rim.x > 0.9 && rim.z > 0.3)
        // The sides are where 90 of the 110 degrees are.
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5 + 0.5 * 90 / 110, v: 0.5), [1, 0, 0]))
    }

    @Test func aFisheyeCircleLiesInTheMiddleOfAWidePicture() {
        let mesh = SurfaceMesh.fisheye(fieldOfView: 180, eyeAspect: 2, radius: 1)
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.75, v: 0.5), [1, 0, 0]))
        #expect(Self.isNear(Self.direction(in: mesh, atU: 0.5, v: 1), [0, 1, 0]))
        #expect(mesh.coordinates.allSatisfy { $0.x >= 0.2499 && $0.x <= 0.7501 })
    }

    private static let right = SIMD3<Float>(1, 0, 0), up = SIMD3<Float>(0, 1, 0), ahead = SIMD3<Float>(0, 0, -1)

    /// The middles of the six places in the frame, from the top left, rows first.
    private static func faceMiddles(of faces: CubeFaces) -> [SIMD3<Float>] {
        let mesh = SurfaceMesh.cubemap(faces, inset: 0, radius: 1)
        return [0.75, 0.25].flatMap { v in
            [1.0 / 6, 0.5, 5.0 / 6].map { u in Self.direction(in: mesh, atU: Float(u), v: Float(v)) }
        }
    }

    @Test func aCubesFacesLookTheirOwnWays() {
        let (right, up, ahead) = (Self.right, Self.up, Self.ahead)
        let standard = [right, -right, up, -up, ahead, -ahead]
        for (found, expected) in zip(Self.faceMiddles(of: .standard), standard) { #expect(Self.isNear(found, expected)) }
        for (found, expected) in zip(Self.faceMiddles(of: .turned), standard) { #expect(Self.isNear(found, expected)) }
        let equiAngular = [-right, ahead, right, -up, -ahead, up]
        for (found, expected) in zip(Self.faceMiddles(of: .equiAngular), equiAngular) { #expect(Self.isNear(found, expected)) }
    }

    @Test func theTopFaceIsTurnedBetweenTheTwoArrangements() {
        // A little below the upper edge of the top face's place, in its middle.
        let standard = Self.direction(in: SurfaceMesh.cubemap(.standard, inset: 0, radius: 1), atU: 5.0 / 6, v: 0.96)
        #expect(standard.y > 0.5 && standard.z < -0.5)
        let turned = Self.direction(in: SurfaceMesh.cubemap(.turned, inset: 0, radius: 1), atU: 5.0 / 6, v: 0.96)
        #expect(turned.y > 0.5 && turned.z > 0.5)
    }

    @Test func theFrontFaceIsUprightAndNotMirrored() {
        for faces in CubeFaces.allCases {
            let mesh = SurfaceMesh.cubemap(faces, inset: 0, radius: 1)
            // The front face's place: bottom middle, or top middle for the equi-angular one.
            let v: Float = faces == .equiAngular ? 0.75 : 0.25
            #expect(Self.direction(in: mesh, atU: 0.5 + 0.1, v: v).x > 0.2)
            #expect(Self.direction(in: mesh, atU: 0.5, v: v + 0.15).y > 0.2)
        }
    }

    @Test func equiAngularFacesAreSpacedByAngle() {
        // A quarter of the way across the front face is 22.5 degrees from its middle,
        // where an ordinary cube has about 26.6.
        let angle = { (faces: CubeFaces, v: Float) -> Float in
            let direction = Self.direction(in: SurfaceMesh.cubemap(faces, inset: 0, radius: 1), atU: 0.5 + 1.0 / 12, v: v)
            return atan2(direction.x, -direction.z) * 180 / .pi
        }
        #expect(abs(angle(.equiAngular, 0.75) - 22.5) < 0.5)
        #expect(abs(angle(.standard, 0.25) - 26.57) < 0.5)
    }

    @Test func unusedEdgesOfAFaceAreNotDrawn() {
        let mesh = SurfaceMesh.cubemap(.standard, inset: 0.1, radius: 1)
        // The first face keeps to the inner part of its third of the width.
        let first = mesh.coordinates.prefix(25 * 25)
        #expect(abs(first.map(\.x).min()! - 0.1 / 3) < 0.0001)
        #expect(abs(first.map(\.x).max()! - 0.9 / 3) < 0.0001)
    }

    @Test(arguments: [
        Projection.equirectangular360, .equirectangular180, .fisheye(fieldOfView: 190), .fisheye(fieldOfView: 220),
        .cubemap(.standard, inset: 0), .cubemap(.turned, inset: 0.02), .cubemap(.equiAngular, inset: 0),
    ])
    func everyTriangleFacesTheViewer(projection: Projection) throws {
        let mesh = try #require(SurfaceMesh(projection, eyeAspect: 1, radius: 5))
        #expect(mesh.positions.allSatisfy { abs(simd_length($0) - 5) < 0.001 })
        #expect(mesh.coordinates.allSatisfy { $0.x >= -0.0001 && $0.x <= 1.0001 && $0.y >= -0.0001 && $0.y <= 1.0001 })
        #expect(!mesh.indices.isEmpty && mesh.indices.count % 3 == 0)
        for start in stride(from: 0, to: mesh.indices.count, by: 3) {
            let p = (0..<3).map { mesh.positions[Int(mesh.indices[start + $0])] }
            #expect(simd_dot(simd_cross(p[1] - p[0], p[2] - p[0]), (p[0] + p[1] + p[2]) / 3) < 0)
        }
    }

    @Test func aFlatPictureHasNoSurfaceAroundTheViewer() {
        #expect(SurfaceMesh(.flat, eyeAspect: 1, radius: 1) == nil)
    }
}
