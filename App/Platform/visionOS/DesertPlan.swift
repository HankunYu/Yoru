import Foundation
import simd

/// The lake bed as it lies: the ground, the stones and the hills, in meters. The viewer
/// sits at x = z = 0 looking along -z.
///
/// Around the viewer is a low shore at the height of the real floor. Ahead it falls off
/// to the bed of the lake, which leaves the picture the room it takes below the eyes, and
/// goes on level to the hills.
enum DesertPlan {
    /// A small piece of a surface, one for each texel of the light map.
    struct Surfel {
        /// w: the part of the light it gives back.
        var place: SIMD4<Float>
        /// w: how open it lies to the sky.
        var normal: SIMD4<Float>
    }

    struct Mesh {
        var positions: [SIMD3<Float>] = []
        var coordinates: [SIMD2<Float>] = []
        var indices: [UInt32] = []

        /// Two triangles for each cell of a grid of points already there.
        mutating func addGrid(from start: Int, columns: Int, rows: Int) {
            for row in 0..<(rows - 1) {
                for column in 0..<(columns - 1) {
                    let a = UInt32(start + row * columns + column), b = a + 1
                    let c = a + UInt32(columns), d = c + 1
                    indices += [a, c, b, b, c, d]
                }
            }
        }
    }

    // MARK: - The ground

    /// How far below the shore the lake bed lies.
    static let bed: Float = 1.1
    /// Texels of the ground's light along each side.
    static let groundTexels = 432
    private static let groundCells = 180
    // Fine around the viewer and the picture, coarse towards the horizon.
    private static let near: Float = 10, far: Float = 400
    private static let middle = SIMD2<Float>(0, -1)
    private static let groundAlbedo: Float = 0.19

    /// Where a point of the ground's map lies, from 0 to 1 along each side.
    private static func spot(_ at: SIMD2<Float>) -> SIMD2<Float> {
        func reach(_ part: Float) -> Float {
            let s = part * 2 - 1
            return near * s + (far - near) * pow(abs(s), 9) * (s < 0 ? -1 : 1)
        }
        return middle + SIMD2(reach(at.x), reach(at.y))
    }

    static func height(_ at: SIMD2<Float>) -> Float {
        let away = simd_length(at)
        // The shoreline wanders; the slope is gentle, and longer in some places.
        let ahead = -at.y + (Noise.value(at.x / 3.1, 4.7) - 0.5) * 1.6 + at.x * at.x * 0.012
        let slope = Noise.smooth(1.1, 4.3 + (Noise.value(at.x / 4.3, 9.1) - 0.5) * 1.2, ahead)
        // Level under the feet, and too far off to be told from level.
        let uneven = Noise.smooth(0.5, 2.5, away) * (1 - Noise.smooth(30, 80, away))
        let swell = (Noise.value(at.x / 2.7 + 31, at.y / 2.7) - 0.5) * 0.09 + (Noise.value(at.x / 0.8, at.y / 0.8 + 17) - 0.5) * 0.03
        return -bed * slope + swell * uneven * (0.35 + 0.65 * (1 - slope) + 0.5 * slope * (1 - slope))
    }

    private static func groundPoint(_ at: SIMD2<Float>) -> SIMD3<Float> {
        let spot = spot(at)
        return [spot.x, height(spot), spot.y]
    }

    static func groundMesh(mapSize: SIMD2<Float>) -> Mesh {
        var mesh = Mesh()
        let count = groundCells + 1
        for row in 0..<count {
            for column in 0..<count {
                let at = SIMD2(Float(column), Float(row)) / Float(groundCells)
                mesh.positions.append(groundPoint(at))
                mesh.coordinates.append((at * Float(groundTexels - 1) + 0.5) / mapSize)
            }
        }
        mesh.addGrid(from: 0, columns: count, rows: count)
        return mesh
    }

    // MARK: - The stones

    struct Stone {
        var center: SIMD3<Float>
        /// Half its size, before it is turned.
        var size: SIMD3<Float>
        var turn: Float
        /// The flat faces it is broken along: a direction, and how far out.
        var faces: [SIMD4<Float>]

        /// The surface in a direction from the middle, by a square laid around the whole.
        func point(_ at: SIMD2<Float>) -> SIMD3<Float> {
            // Octahedral, with the top in the middle and the bottom, in the ground, at the rim.
            var p = at * 2 - 1
            let y = 1 - abs(p.x) - abs(p.y)
            if y < 0 { p = SIMD2((1 - abs(p.y)) * (p.x < 0 ? -1 : 1), (1 - abs(p.x)) * (p.y < 0 ? -1 : 1)) }
            let way = simd_normalize(SIMD3(p.x, y, p.y))
            var reach: Float = 1.15
            for face in faces {
                let slant = simd_dot(way, SIMD3(face.x, face.y, face.z))
                if slant > 0.01 { reach = min(reach, face.w / slant) }
            }
            // Worn, and chipped more finely than that; the finest is in the drawing.
            reach *= 1 + 0.10 * (Noise.value(way.x * 2.3 + center.x * 7, way.z * 2.3 + way.y * 3.1) - 0.5)
                + 0.07 * (Noise.value(way.x * 6.1 + center.z * 5, way.z * 6.1 - way.y * 5.3) - 0.5)
                + 0.035 * (Noise.value(way.x * 13 - way.y * 7, way.z * 13 + way.y * 11 + center.x * 3) - 0.5)
            let point = way * reach * size
            return center + SIMD3(cos(turn) * point.x + sin(turn) * point.z, point.y, cos(turn) * point.z - sin(turn) * point.x)
        }
    }

    /// Texels of a stone's light along each side, and how many stones there are to a row.
    static let stoneTexels = 48
    static let stonesPerRow = groundTexels / stoneTexels
    private static let stoneAlbedo: Float = 0.15

    static let stones: [Stone] = {
        var random = Random(seed: 41)
        // Loose groups at either side; nothing between the viewer and the picture.
        let groups: [(center: SIMD2<Float>, spread: Float, count: Int, largest: Float)] = [
            ([-3.0, -2.5], 0.9, 8, 0.17), ([3.5, -2.3], 1.7, 8, 0.22), ([2.3, -1.0], 0.5, 4, 0.09),
            ([-5.6, -5.6], 1.6, 5, 0.30), ([6.8, -1.6], 1.5, 3, 0.18), ([-3.6, 1.8], 0.9, 2, 0.14),
        ]
        var stones: [Stone] = []
        for group in groups {
            for index in 0..<group.count {
                let angle = random.next() * 2 * .pi, away = group.spread * pow(random.next(), 0.7)
                let spot = group.center + SIMD2(cos(angle), sin(angle)) * away
                // One large, and the others ever smaller.
                let size = index == 0 ? group.largest : group.largest * (0.16 + 0.45 * pow(random.next(), 2))
                let shape = SIMD3(1, 0.55 + 0.3 * random.next(), 0.65 + 0.3 * random.next())
                let faces = (0..<11).map { _ in
                    let up = random.next() * 1.6 - 0.6, around = random.next() * 2 * .pi
                    return SIMD4(simd_normalize(SIMD3(cos(around), up, sin(around))), 0.62 + 0.36 * random.next())
                }
                stones.append(Stone(
                    center: SIMD3(spot.x, height(spot) + size * shape.y * (0.25 * random.next() - 0.2), spot.y),
                    size: shape * size, turn: random.next() * 2 * .pi, faces: faces
                ))
            }
        }
        return stones
    }()

    /// The corner of a stone's part of the map, in texels, below the ground's.
    private static func stoneCorner(_ index: Int) -> SIMD2<Int> {
        SIMD2(index % stonesPerRow * stoneTexels, groundTexels + index / stonesPerRow * stoneTexels)
    }

    static let mapSize = SIMD2(groundTexels, groundTexels + (stones.count + stonesPerRow - 1) / stonesPerRow * stoneTexels)

    static func stoneMesh(mapSize: SIMD2<Float>) -> Mesh {
        var mesh = Mesh()
        for (index, stone) in stones.enumerated() {
            let start = mesh.positions.count, corner = stoneCorner(index)
            for row in 0..<stoneTexels {
                for column in 0..<stoneTexels {
                    mesh.positions.append(stone.point(SIMD2(Float(column), Float(row)) / Float(stoneTexels - 1)))
                    mesh.coordinates.append((SIMD2(Float(corner.x + column), Float(corner.y + row)) + 0.5) / mapSize)
                }
            }
            mesh.addGrid(from: start, columns: stoneTexels, rows: stoneTexels)
        }
        return mesh
    }

    // MARK: - What is lit

    static func surfels() -> [Surfel] {
        // Ready before the rows, which are worked out side by side, ask for them.
        let stones = stones, size = mapSize
        return [Surfel](unsafeUninitializedCapacity: size.x * size.y) { buffer, count in
            nonisolated(unsafe) let surfels = buffer
            DispatchQueue.concurrentPerform(iterations: size.y) { row in
                for column in 0..<size.x {
                    let surfel = row < groundTexels
                        ? groundSurfel(column, row, stones) : stoneSurfel(column, row - groundTexels, stones)
                    surfels.initializeElement(at: row * size.x + column, to: surfel)
                }
            }
            count = size.x * size.y
        }
    }

    private static func groundSurfel(_ column: Int, _ row: Int, _ stones: [Stone]) -> Surfel {
        let spot = spot(SIMD2(Float(column), Float(row)) / Float(groundTexels - 1))
        let step = 0.04 + simd_length(spot) * 0.01
        let here = height(spot)
        let slope = SIMD2(height(spot + [step, 0]) - here, height(spot + [0, step]) - here) / step
        // Broad patches, larger than what the drawing holds. Not far off: seen that flat
        // they are stripes, as on water.
        let near = 1 - Noise.smooth(15, 90, simd_length(spot))
        let tone = 1 + 0.56 * near * (-0.5 + 0.6 * Noise.value(spot.x / 11, spot.y / 11 + 3) + 0.4 * Noise.value(spot.x / 37 + 5, spot.y / 37))
        var open: Float = 1
        for stone in stones {
            // A stone keeps the sky off the ground at its foot.
            let apart = simd_distance(spot, SIMD2(stone.center.x, stone.center.z)) / stone.size.x
            if apart < 3 { open *= 1 - 0.6 * exp(-max(apart - 0.8, 0) * 2.5) }
        }
        return Surfel(
            place: SIMD4(spot.x, here, spot.y, groundAlbedo * tone),
            normal: SIMD4(simd_normalize(SIMD3(-slope.x, 1, -slope.y)), open)
        )
    }

    private static func stoneSurfel(_ column: Int, _ row: Int, _ stones: [Stone]) -> Surfel {
        let index = row / stoneTexels * stonesPerRow + column / stoneTexels
        guard index < stones.count, column / stoneTexels < stonesPerRow else { return Surfel(place: .zero, normal: [0, 1, 0, 0]) }
        let stone = stones[index], step: Float = 0.5 / Float(stoneTexels - 1)
        let at = SIMD2(Float(column % stoneTexels), Float(row % stoneTexels)) / Float(stoneTexels - 1)
        // Kept off the rim, where the square folds over.
        let inside = simd_clamp(at, SIMD2(repeating: step), SIMD2(repeating: 1 - step))
        let place = stone.point(inside), out = place - stone.center
        var normal = simd_cross(
            stone.point(inside + [0, step]) - stone.point(inside - [0, step]),
            stone.point(inside + [step, 0]) - stone.point(inside - [step, 0])
        )
        normal = simd_length(normal) > 1e-9 ? simd_normalize(normal) : simd_normalize(out)
        if simd_dot(normal, out) < 0 { normal = -normal }
        let above = (place.y - height([place.x, place.z])) / stone.size.y
        return Surfel(place: SIMD4(place, stoneAlbedo), normal: SIMD4(normal, 0.35 + 0.65 * Noise.smooth(-0.1, 0.6, above)))
    }

    // MARK: - The hills

    /// The ridges, the farthest first.
    static let ridgeDistances: [Float] = [330, 290, 250]

    /// How often a ridge's drawing is laid around the viewer.
    static let ridgeRepeats: Float = 5

    /// How high a ridge rises over the horizon, in degrees, in a direction counted from
    /// straight ahead to the right.
    private static func ridge(_ index: Int, at angle: Float) -> Float {
        let seed = Float(index) * 23.7
        let around = SIMD2(cos(angle), sin(angle))
        func layer(_ scale: Float) -> Float {
            Noise.value(around.x * scale + seed, around.y * scale + seed * 0.37)
        }
        // Slopes that come to an edge, not waves.
        let edged = 1 - abs(layer(5.5) * 2 - 1)
        let shape = 0.50 * layer(2.1) + 0.30 * edged + 0.13 * layer(15) + 0.05 * layer(43) + 0.02 * layer(120)
        // Low and wide open ahead; one mass behind the viewer's right shoulder.
        let ahead = 1 - Noise.smooth(0.55, 1.5, abs(angle))
        let mass = exp(-pow((angle - 2.1) / 0.45, 2))
        let tallest: Float = [3.4, 3.0, 1.9][index]
        let floor: Float = [0.20, 0.30, 0.40][index]
        return max(shape - floor, 0) * tallest * 1.7 * (1 - 0.72 * ahead) + (index == 1 ? mass * 3.4 * (0.6 + 0.5 * shape) : 0)
    }

    static func ridgeMesh(_ index: Int) -> Mesh {
        var mesh = Mesh()
        let count = 1441, distance = ridgeDistances[index]
        for row in 0..<2 {
            for column in 0..<count {
                let turn = Float(column) / Float(count - 1) * 2 * .pi
                let rise = ridge(index, at: turn > .pi ? turn - 2 * .pi : turn) * .pi / 180
                let height = row == 0 ? 1.4 + distance * tan(rise) : -6
                mesh.positions.append([sin(turn) * distance, height, -cos(turn) * distance])
                // Along the texture by height, so that the haze lies level; past its ends it
                // goes on as it was there.
                mesh.coordinates.append([turn / (2 * .pi) * ridgeRepeats, (height - 1.4) / distance * 180 / .pi / 7])
            }
        }
        mesh.addGrid(from: 0, columns: count, rows: 2)
        return mesh
    }

    // MARK: - The sky

    static let skyDistance: Float = 900
    /// The sky's drawing reaches this far down from straight up, in degrees, at the edge of
    /// its circle. As in DesertDrawings.metal.
    static let skyReach: Float = 100

    /// The sky, with the drawing laid over it as a round map around the zenith.
    static func skyMesh() -> Mesh {
        var mesh = Mesh()
        let columns = 97, rows = 65
        for row in 0..<rows {
            let down = Float(row) / Float(rows - 1) * skyReach * .pi / 180
            for column in 0..<columns {
                let turn = Float(column) / Float(columns - 1) * 2 * .pi
                let way = SIMD2(sin(turn), -cos(turn))
                mesh.positions.append(SIMD3(way.x * sin(down), cos(down), way.y * sin(down)) * skyDistance)
                mesh.coordinates.append(0.5 + way * Float(row) / Float(rows - 1) * 0.5)
            }
        }
        mesh.addGrid(from: 0, columns: columns, rows: rows)
        return mesh
    }

    /// How many brightnesses the drawing of the stars holds, side by side.
    static let starKinds = 10

    /// The stars, each a small square with a soft dot. Never a point: one smaller than
    /// what the display resolves would flicker as the head turns.
    static func starMesh() -> Mesh {
        var mesh = Mesh(), random = Random(seed: 7)
        let count = 2800
        for _ in 0..<count {
            let up = random.next(), turn = random.next() * 2 * .pi
            // Many faint ones to each that stands out.
            let kind = min(Int(pow(random.next(), 0.42) * Float(starKinds)), starKinds - 1)
            let elevation = asin(up) * 180 / .pi
            // The air near the horizon swallows the faint ones.
            if elevation < 3 || random.next() > Noise.smooth(2, 20, elevation) { continue }
            let flat = sqrt(1 - up * up)
            let way = SIMD3(sin(turn) * flat, up, -cos(turn) * flat)
            let right = simd_normalize(simd_cross(way, abs(up) > 0.95 ? [1, 0, 0] : [0, 1, 0])), top = simd_cross(right, way)
            let half = skyDistance * 0.96 * tan((kind == 0 ? 0.17 : 0.13) * .pi / 180)
            let start = UInt32(mesh.positions.count), cell = Float(kind) / Float(starKinds)
            for corner in [SIMD2<Float>(0, 0), [1, 0], [1, 1], [0, 1]] {
                let aside = (corner * 2 - 1) * half
                mesh.positions.append(way * skyDistance * 0.96 + right * aside.x + top * aside.y)
                mesh.coordinates.append([cell + corner.x / Float(starKinds), corner.y])
            }
            mesh.indices += [start, start + 1, start + 2, start, start + 2, start + 3]
        }
        return mesh
    }
}

/// The same numbers every time.
private struct Random {
    private var state: UInt64

    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> Float {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
    }
}

private enum Noise {
    static func smooth(_ from: Float, _ to: Float, _ value: Float) -> Float {
        let part = min(max((value - from) / (to - from), 0), 1)
        return part * part * (3 - 2 * part)
    }

    /// Smooth, from 0 to 1, about one hill for each unit.
    static func value(_ x: Float, _ y: Float) -> Float {
        let cx = x.rounded(.down), cy = y.rounded(.down)
        func soft(_ f: Float) -> Float { f * f * f * (f * (f * 6 - 15) + 10) }
        let fx = soft(x - cx), fy = soft(y - cy)
        func corner(_ i: Int32, _ j: Int32) -> Float {
            var n = UInt32(bitPattern: Int32(cx) &+ i) &* 374_761_393 &+ UInt32(bitPattern: Int32(cy) &+ j) &* 668_265_263
            n = (n ^ (n >> 13)) &* 1_274_126_177
            return Float(n ^ (n >> 16)) / 4_294_967_296
        }
        let low = corner(0, 0) + (corner(1, 0) - corner(0, 0)) * fx
        let high = corner(0, 1) + (corner(1, 1) - corner(0, 1)) * fx
        return low + (high - low) * fy
    }
}
