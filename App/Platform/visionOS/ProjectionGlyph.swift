import simd
import SwiftUI

/// A line drawing of a projection: the surface the picture lies on, with the viewer inside
/// it. Told apart by form and brightness alone. A full globe is 360°, half of one 180°, the
/// same half in rings a fisheye, a box a cubemap, and a box with its faces divided an
/// equi-angular one.
struct ProjectionGlyph: View {
    enum Size {
        /// For a tile to choose by.
        case large
        /// For a line of text: without the viewer, who would be a blot there.
        case small
    }

    let projection: Projection
    var size = Size.large

    var body: some View {
        Canvas { context, canvas in
            let isLarge = size == .large
            // All measures are for a drawing 64 points high.
            let unit = canvas.height / 64
            let drawing = Drawing(projection)
            let middle = drawing.middle
            func place(_ point: SIMD3<Double>) -> CGPoint {
                let flat = drawing.eye.project(point)
                return CGPoint(
                    x: canvas.width / 2 + (flat.x - middle.x) * drawing.scale * unit,
                    y: canvas.height / 2 + (flat.y - middle.y) * drawing.scale * unit
                )
            }
            func path(_ lines: [[SIMD3<Double>]]) -> Path {
                Path { path in
                    for line in lines { path.addLines(line.map(place)) }
                }
            }
            func stroke(_ lines: [[SIMD3<Double>]], opacity: Double, width: Double) {
                let style = StrokeStyle(lineWidth: width * (isLarge ? unit : 1), lineCap: .round, lineJoin: .round)
                context.stroke(path(lines), with: .color(.white.opacity(opacity)), style: style)
            }

            let surface = drawing.surfaces.reduce(Path()) { $0.union(path([$1])) }
            context.fill(surface, with: .color(.white.opacity(0.13)))
            stroke(drawing.fine, opacity: 0.5, width: isLarge ? 1.4 : 1.1)
            stroke(drawing.outline, opacity: 1, width: isLarge ? 2.4 : 1.9)
            if isLarge {
                let center = place([0, -0.02, 0])
                // A gap all around keeps the lines behind from running into the viewer.
                context.blendMode = .destinationOut
                context.fill(viewer(at: center, unit: unit, margin: 2), with: .color(.black))
                context.blendMode = .normal
                context.fill(viewer(at: center, unit: unit, margin: 0), with: .color(.white))
            }
            stroke(drawing.near, opacity: 0.55, width: isLarge ? 1.6 : 1.1)
        }
        .frame(width: size == .large ? 110 : 48, height: size == .large ? 64 : 40)
        .accessibilityHidden(true)
    }

    /// Head and shoulders.
    private func viewer(at center: CGPoint, unit: Double, margin: Double) -> Path {
        func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> CGRect {
            CGRect(x: center.x + x * unit, y: center.y + y * unit, width: width * unit, height: height * unit)
                .insetBy(dx: -margin * unit, dy: -margin * unit)
        }
        let head = Path(ellipseIn: rect(-5.2, -5.2, 10.4, 10.4))
        let shoulders = Path(roundedRect: rect(-9.2, 6.9, 18.4, 10.6), cornerRadius: (5.3 + margin) * unit)
        return head.union(shoulders)
    }
}

/// From where a drawing is seen: far off, so that nothing grows smaller with distance and a
/// globe's outline is a circle.
private struct Eye {
    let toward: SIMD3<Double>
    let right: SIMD3<Double>
    let up: SIMD3<Double>

    init(from place: SIMD3<Double>) {
        toward = -simd_normalize(place)
        right = simd_normalize(simd_cross(toward, [0, 1, 0]))
        up = simd_cross(right, toward)
    }

    func project(_ point: SIMD3<Double>) -> SIMD2<Double> {
        [simd_dot(point, right), -simd_dot(point, up)]
    }
}

/// The lines of a projection in space, the viewer at the origin looking along -z.
private struct Drawing {
    typealias Line = [SIMD3<Double>]

    var eye = Eye(from: [2.6, 2, 4.6])
    /// Points to one unit of length.
    var scale = 0.0
    var surfaces: [Line] = []
    var outline: [Line] = []
    /// What is only there to tell it apart.
    var fine: [Line] = []
    /// What lies between us and the viewer.
    var near: [Line] = []
    /// What is in the middle of the drawing, in the eye's plane.
    var middle: SIMD2<Double> = .zero

    init(_ projection: Projection) {
        switch projection {
        case .flat: makeScreen()
        case .equirectangular(let region) where region.longitudeSpan <= 180: makeDome(rings: false)
        case .equirectangular: makeGlobe()
        case .fisheye: makeDome(rings: true)
        case .cubemap(let faces, _): makeBox(isDivided: faces == .equiAngular)
        }
    }

    private mutating func makeScreen() {
        scale = 33
        let corners: Line = [[-1.12, -0.52, -0.95], [1.12, -0.52, -0.95], [1.12, 0.76, -0.95], [-1.12, 0.76, -0.95]]
        surfaces = [corners]
        outline = [corners + [corners[0], corners[1]]]
        // The viewer stands out below the screen and belongs to what is centered.
        center(on: corners + [[-0.22, -0.62, 0], [0.22, 0.2, 0]])
    }

    /// The half ahead, seen from the side: from behind it would look whole.
    private mutating func makeDome(rings: Bool) {
        eye = Eye(from: [4.6, 1.7, 2.7])
        scale = 29.5
        let rim = Self.line(0, 360) { [cos($0), sin($0), 0] }
        // Where the dome turns out of sight, as far as it reaches.
        let turn = atan2(eye.up.z, eye.right.z) * 180 / .pi
        let edge = Self.line(turn + 90, turn + 270) { [eye] in cos($0) * eye.right + sin($0) * eye.up }
        surfaces = [rim, edge]
        outline = [rim, edge]
        if rings {
            fine = [24.0, 57].map { degrees in
                let angle = degrees * .pi / 180
                return Self.line(0, 360) { [sin(angle) * cos($0), sin(angle) * sin($0), -cos(angle)] }
            }
        } else {
            fine = [-45.0, 0, 45].map { Self.meridian($0, from: -90, to: 90) }
                + [-40.0, 0, 40].map { Self.parallel($0, from: -90, to: 90) }
        }
        center(on: rim + edge)
    }

    private mutating func makeGlobe() {
        scale = 28.5
        let edge = Self.line(0, 360) { [eye] in cos($0) * eye.right + sin($0) * eye.up }
        surfaces = [edge]
        outline = [edge]
        let lines = [20.0, 80, 140].map { Self.meridian($0, from: 0, to: 360) }
            + [-40.0, 40].map { Self.parallel($0, from: 0, to: 360) }
        // Only the far side; the equator alone goes all the way around the viewer.
        fine = lines.flatMap(farParts) + [Self.parallel(0, from: 0, to: 360)]
    }

    private mutating func makeBox(isDivided: Bool) {
        scale = 23.5
        let half = 0.8
        func point(_ axis: Int, _ depth: Double, _ across: Double, _ along: Double) -> SIMD3<Double> {
            var point = SIMD3<Double>()
            point[axis] = depth * half
            point[(axis + 1) % 3] = across * half
            point[(axis + 2) % 3] = along * half
            return point
        }
        for axis in 0..<3 {
            // The three faces beyond the viewer.
            surfaces.append([point(axis, -1, -1, -1), point(axis, -1, 1, -1), point(axis, -1, 1, 1), point(axis, -1, -1, 1)])
            if isDivided {
                // In three by angle, which is what sets this cube apart from the plain one.
                let third = tan(Double.pi / 12)
                for place in [-third, third] {
                    fine.append([point(axis, -1, place, -1), point(axis, -1, place, 1)])
                    fine.append([point(axis, -1, -1, place), point(axis, -1, 1, place)])
                }
            }
            // The edges along this axis; the one nearest to us goes before the viewer.
            for across in [-1.0, 1] {
                for along in [-1.0, 1] {
                    let edge = [point(axis, -1, across, along), point(axis, 1, across, along)]
                    if across > 0, along > 0 { near.append(edge) } else { outline.append(edge) }
                }
            }
        }
    }

    private mutating func center(on points: Line) {
        let flat = points.map(eye.project)
        let low = flat.reduce(flat[0]) { simd_min($0, $1) }, high = flat.reduce(flat[0]) { simd_max($0, $1) }
        middle = (low + high) / 2
    }

    /// The parts of a line on the globe that lie on its far side.
    private func farParts(of line: Line) -> [Line] {
        line.split { simd_dot($0, eye.toward) < 0 }.map(Array.init)
    }

    private static func line(_ start: Double, _ end: Double, _ point: (Double) -> SIMD3<Double>) -> Line {
        stride(from: start, through: end, by: (end - start) / 90).map { point($0 * .pi / 180) }
    }

    private static func meridian(_ longitude: Double, from start: Double, to end: Double) -> Line {
        let angle = longitude * .pi / 180
        return line(start, end) { [sin(angle) * cos($0), sin($0), -cos(angle) * cos($0)] }
    }

    private static func parallel(_ latitude: Double, from start: Double, to end: Double) -> Line {
        let angle = latitude * .pi / 180
        return line(start, end) { [cos(angle) * sin($0), sin(angle), -cos(angle) * cos($0)] }
    }
}
