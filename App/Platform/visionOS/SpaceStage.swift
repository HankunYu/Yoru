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
    // Whether the pivot stands where a head was seen, not at the stand-in place.
    private var isPlaced = false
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

    /// Takes the picture away. Where it stood stays: the next one stands there too.
    func clear() {
        surface?.removeFromParent()
        surface = nil
        projection = nil
    }

    /// The space opened: the picture's place is where the viewer is and faces now,
    /// whenever the first frame comes.
    func enter() {
        isPlaced = false
        pivot.isEnabled = false
        recenter()
    }

    /// The space closed: nothing of the place holds for the next time.
    func leave() {
        placement?.cancel()
        clear()
        isPlaced = false
        pivot.isEnabled = false
    }

    /// Puts the picture where the viewer is and faces now. `onFailure` is called when
    /// the head could not be seen and the picture stays.
    func recenter(onFailure: (() -> Void)? = nil) {
        placement?.cancel()
        placement = Task { [weak self] in
            guard let self else { return }
            if await !place(), !Task.isCancelled { onFailure?() }
        }
    }

    /// The system recentered the world: its origin is now under the viewer, facing the
    /// way they do, and that is where the picture goes. Not by the head's pose: for a
    /// moment after the system is done the pose is still told in the old world, and a
    /// picture placed by it stood off by as much as the viewer had turned (found on
    /// the headset: only a second recentering got it right).
    func recenterOnNewWorld() {
        placement?.cancel()
        let height = tracking.head?.columns.3.y ?? pivot.position.y
        pivot.position = [0, height, 0]
        heading = simd_quatf(angle: 0, axis: [0, 1, 0])
        orient()
        pivot.isEnabled = true
        isPlaced = true
        Log.player.info("Recentered on the new world, head height \(height)")
        // Looked at again once the pose has caught up: should the origin not be where
        // it is taken to be, the head says so.
        placement = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !Task.isCancelled, let head = tracking.head else { return }
            let forward = -SIMD3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
            let bearing = SIMD2(forward.x, forward.z)
            guard simd_length(bearing) >= 0.2 else { return }
            let off = abs(atan2(-bearing.x, -bearing.y))
            let away = simd_length(SIMD2(head.columns.3.x, head.columns.3.z))
            Log.player.info("A second after recentering the head is \(off * 180 / .pi)° and \(away) m off the origin")
            if off > Self.originTolerance.angle || away > Self.originTolerance.distance {
                stand(at: head, keepsHeadingAtPole: false)
            }
        }
    }

    // How far the head may be from the new world's origin a second after recentering
    // before the origin is not believed: more than a head moves by itself in that time.
    private static let originTolerance = (angle: Float(20 * Double.pi / 180), distance: Float(0.4))

    /// Stops a placement that has not happened yet.
    func cancelRecentering() {
        guard isPlaced else { return }
        placement?.cancel()
    }

    /// Sets the picture level again, keeping where it faces.
    func level() {
        setTilt(0)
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
    /// It does not follow the head afterwards. False when the head could not be seen:
    /// a picture that has its place keeps it then, and does not jump to a made-up one.
    private func place() async -> Bool {
        // Running already, the head is read at once: not after a wait for the hands.
        if tracking.head == nil { await tracking.run() }
        var head: simd_float4x4?
        // The pose is not there in the first moments after tracking starts.
        for _ in 0..<40 where head == nil {
            head = tracking.head
            if head == nil { try? await Task.sleep(for: .milliseconds(50)) }
        }
        guard !Task.isCancelled else { return true }
        guard let head else {
            guard !isPlaced else { return false }
            // No pose and no place yet, as in the simulator: about where a standing
            // viewer's head is, until the head is seen.
            pivot.position = [0, 1.5, 0]
            heading = simd_quatf(angle: 0, axis: [0, 1, 0])
            orient()
            pivot.isEnabled = true
            await placeWhenSeen()
            return true
        }
        stand(at: head, keepsHeadingAtPole: isPlaced)
        return true
    }

    /// Waits for the head to be seen, for a picture that stands at the stand-in place.
    private func placeWhenSeen() async {
        while !Task.isCancelled, !isPlaced {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let head = tracking.head else { continue }
            stand(at: head, keepsHeadingAtPole: false)
        }
    }

    private func stand(at head: simd_float4x4, keepsHeadingAtPole: Bool) {
        let forward = -SIMD3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
        let up = SIMD3(head.columns.1.x, head.columns.1.y, head.columns.1.z)
        var bearing = SIMD2(forward.x, forward.z)
        // Looking straight up or down, forward has no heading. The one the picture has
        // is the best there is, lying back for one; with none, the top of the head.
        if simd_length(bearing) < 0.2 {
            bearing = keepsHeadingAtPole ? .zero : (forward.y > 0 ? -SIMD2(up.x, up.z) : SIMD2(up.x, up.z))
        }
        pivot.position = SIMD3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
        if bearing != .zero {
            heading = simd_quatf(angle: atan2(-bearing.x, -bearing.y), axis: [0, 1, 0])
        }
        orient()
        pivot.isEnabled = true
        isPlaced = true
    }
}
