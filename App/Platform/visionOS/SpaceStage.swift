import CoreGraphics
import RealityKit
import simd

/// What the immersive space holds: the picture on a screen ahead of the viewer, or on a
/// dome or sphere around them. Anything else that is to stand around the screen later
/// goes under `root` beside it.
@MainActor
final class SpaceStage: PictureSurface {
    let root = Entity()

    /// A flat screen: how far ahead, and the box it is fitted into, in meters.
    private static let screenDistance: Float = 4
    private static let screenBox = SIMD2<Float>(5.2, 2.9)
    private static let domeRadius: Float = 10

    // Stands where the viewer's head was when the picture was placed, turned to where
    // they faced.
    private let pivot = Entity()
    private var surface: ModelEntity?
    private var projection: Projection?
    private let tracking: HeadsetTracking
    private var placement: Task<Void, Never>?
    // Where the pivot faces, about the vertical axis.
    private var heading = simd_quatf(angle: 0, axis: [0, 1, 0])

    /// How far the picture is tipped up (or, negative, down) from level, in radians.
    /// The viewer sets it, lying back for one; it stays through recentering and from
    /// file to file.
    private(set) var angle: Float = 0
    var tilt: Float? { angle }

    private static let tiltLimit: Float = .pi / 2
    // Close to level is level: it is the one position that has to be found again.
    private static let levelSnap: Float = 3 * .pi / 180

    // What a look-and-pinch lands on with the picture all around: walls on every side
    // of the viewer. Each is a box seen from outside, which a ray is sure to hit, as
    // it is not from within one hollow shape.
    private static let surroundings: [ShapeResource] = {
        let reach: Float = 8, side: Float = 16, thickness: Float = 0.2
        return [
            ShapeResource.generateBox(width: side, height: side, depth: thickness).offsetBy(translation: [0, 0, -reach]),
            ShapeResource.generateBox(width: side, height: side, depth: thickness).offsetBy(translation: [0, 0, reach]),
            ShapeResource.generateBox(width: thickness, height: side, depth: side).offsetBy(translation: [-reach, 0, 0]),
            ShapeResource.generateBox(width: thickness, height: side, depth: side).offsetBy(translation: [reach, 0, 0]),
            ShapeResource.generateBox(width: side, height: thickness, depth: side).offsetBy(translation: [0, -reach, 0]),
            ShapeResource.generateBox(width: side, height: thickness, depth: side).offsetBy(translation: [0, reach, 0]),
        ]
    }()

    init(tracking: HeadsetTracking) {
        self.tracking = tracking
        root.addChild(pivot)
        pivot.isEnabled = false
    }

    /// Shows the picture, or nothing without a material.
    func show(material: ShaderGraphMaterial?, geometry: PictureGeometry?, projection: Projection) {
        guard let material, let geometry else {
            clear()
            return
        }
        do {
            if surface == nil || projection != self.projection {
                surface?.removeFromParent()
                let mesh = switch projection {
                case .flat: try Meshes.screen()
                case .dome180: try Meshes.dome(radius: Self.domeRadius, longitudeSpan: 180)
                case .sphere360: try Meshes.dome(radius: Self.domeRadius, longitudeSpan: 360)
                }
                let entity = ModelEntity(mesh: mesh, materials: [material])
                // Takes the look-and-pinch gestures of the space.
                entity.components.set(InputTargetComponent())
                entity.components.set(CollisionComponent(
                    shapes: projection == .flat
                        ? [.generateBox(width: 1, height: 1, depth: 0.01)]
                        : Self.surroundings
                ))
                pivot.addChild(entity)
                surface = entity
                self.projection = projection
                // A picture that comes back after the space was away is placed again:
                // the viewer may stand elsewhere.
                if !pivot.isEnabled { recenter() }
            } else {
                surface?.model?.materials = [material]
            }
            if projection == .flat {
                let size = geometry.screenSize(maxWidth: Self.screenBox.x, maxHeight: Self.screenBox.y)
                surface?.scale = [size.x, size.y, 1]
                surface?.position = [0, 0, -Self.screenDistance]
            }
        } catch {
            Log.player.error("Making the picture's surface failed: \(error, privacy: .public)")
        }
    }

    /// Takes the picture away; the next one is placed where the viewer is then.
    func clear() {
        placement?.cancel()
        surface?.removeFromParent()
        surface = nil
        projection = nil
        pivot.isEnabled = false
    }

    /// Puts the picture where the viewer is and faces now.
    func recenter() {
        placement?.cancel()
        placement = Task { [weak self] in await self?.place() }
    }

    /// How far across the picture a point of the space lies, 0 at its leading edge and
    /// 1 at its trailing one; for a picture around the viewer, by the direction.
    func fraction(at point: SIMD3<Float>) -> CGFloat {
        guard let surface, let projection else { return 0.5 }
        switch projection {
        case .flat:
            return CGFloat(surface.convert(position: point, from: nil).x + 0.5)
        case .dome180, .sphere360:
            let local = pivot.convert(position: point, from: nil)
            let span: Float = projection == .dome180 ? .pi : 2 * .pi
            return CGFloat(atan2(local.x, -local.z) / span + 0.5)
        }
    }

    /// Tips the picture about the viewer, keeping its heading.
    func setTilt(_ angle: Float) {
        let angle = min(max(angle, -Self.tiltLimit), Self.tiltLimit)
        self.angle = abs(angle) < Self.levelSnap ? 0 : angle
        orient()
    }

    private func orient() {
        pivot.orientation = heading * simd_quatf(angle: angle, axis: [1, 0, 0])
    }

    /// The direction that is up for the viewer now: the top of the head.
    var viewerUp: SIMD3<Float> {
        guard let head = tracking.head else { return [0, 1, 0] }
        return SIMD3(head.columns.1.x, head.columns.1.y, head.columns.1.z)
    }

    /// The direction that is to the viewer's right now.
    var viewerRight: SIMD3<Float> {
        guard let head = tracking.head else { return heading.act([1, 0, 0]) }
        return SIMD3(head.columns.0.x, head.columns.0.y, head.columns.0.z)
    }

    /// Centers the pivot on the head and turns it to where the head faces, about the
    /// vertical axis only: the picture's top stays straight up however the head is held,
    /// but for the tilt the viewer chose.
    /// It does not follow the head afterwards.
    private func place() async {
        await tracking.run()
        var head: simd_float4x4?
        // The pose is not there in the first moments after tracking starts.
        for _ in 0..<40 where head == nil {
            head = tracking.head
            if head == nil { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard !Task.isCancelled else { return }
        if let head {
            let forward = -SIMD3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
            let up = SIMD3(head.columns.1.x, head.columns.1.y, head.columns.1.z)
            // Looking straight up or down, forward has no heading; the top of the head does.
            var heading = SIMD2(forward.x, forward.z)
            if simd_length(heading) < 0.2 { heading = forward.y > 0 ? -SIMD2(up.x, up.z) : SIMD2(up.x, up.z) }
            pivot.position = SIMD3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
            self.heading = simd_quatf(angle: atan2(-heading.x, -heading.y), axis: [0, 1, 0])
        } else {
            // No pose, as in the simulator: about where a standing viewer's head is.
            pivot.position = [0, 1.5, 0]
            heading = simd_quatf(angle: 0, axis: [0, 1, 0])
        }
        orient()
        pivot.isEnabled = true
    }
}
