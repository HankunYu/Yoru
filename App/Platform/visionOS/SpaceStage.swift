import CoreGraphics
import RealityKit
import simd

/// What the immersive space holds: the picture on a screen ahead of the viewer, or on a
/// dome or sphere around them. Anything else that is to stand around the screen later
/// goes under `root` beside it.
@MainActor
final class SpaceStage: PictureSurface {
    let root = Entity()

    private static let domeRadius: Float = 10

    // Stands where the viewer's head was when the picture was placed, turned to where
    // they faced.
    private let pivot = Entity()
    private var surface: ModelEntity?
    // Between the picture and the real room, darkening the room alone.
    private var veil: ModelEntity?
    /// What the surface was made for: anything else needs another.
    private struct Shape: Equatable {
        var projection: Projection
        var eyeAspect: Float
    }

    private var shape: Shape?
    private let tracking: HeadsetTracking
    private let scenery: SceneryStage
    private var placement: Task<Void, Never>?
    // Whether the pivot stands where a head was seen, not at the stand-in place.
    private var isPlaced = false
    // Where the pivot faces, about the vertical axis.
    private var heading = simd_quatf(angle: 0, axis: [0, 1, 0])

    // How far the viewer has tipped the picture up (or, negative, down) from level, in
    // radians, lying back for one. It stays through recentering and from file to file.
    private var chosenAngle: Float = 0
    // How large a flat picture's screen is, and where it hangs; nil for any other picture.
    private var screen: ScreenFit?
    /// How far the picture is tipped: as the viewer chose, as far as there is room. The
    /// room changes with the place and with how high the head is.
    private var angle: Float { max(chosenAngle, lowestAngle) }
    var tilt: Float? { angle }

    private static let tiltLimit: Float = .pi / 2
    // Close to level is level: it is the one position that has to be found again.
    private static let levelSnap: Float = 3 * .pi / 180
    // What stays free between the picture and the ground, in meters.
    private static let clearance: Float = 0.15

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

    init(tracking: HeadsetTracking, scenery: SceneryStage) {
        self.tracking = tracking
        self.scenery = scenery
        root.addChild(scenery.root)
        root.addChild(pivot)
        pivot.isEnabled = false
    }

    /// Shows the picture, or nothing without a material.
    func show(material: ShaderGraphMaterial?, geometry: PictureGeometry?, projection: Projection, pose: SpherePose?,
              on screen: ScreenFit) {
        guard let material, let geometry else {
            clear()
            return
        }
        do {
            // A fisheye's circle lies in the eye's picture by the picture's shape.
            let shape = Shape(projection: projection, eyeAspect: {
                if case .fisheye = projection { geometry.eyeAspect } else { 1 }
            }())
            if surface == nil || shape != self.shape {
                // Made before the old one goes, so a failure leaves what was there.
                let mesh = try Meshes.surface(projection, eyeAspect: shape.eyeAspect, radius: Self.domeRadius)
                    ?? Meshes.screen()
                surface?.removeFromParent()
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
                self.shape = shape
            } else {
                surface?.model?.materials = [material]
            }
            if projection == .flat {
                let size = geometry.screenSize(maxWidth: screen.width, maxHeight: screen.height)
                surface?.scale = [size.x, size.y, 1]
            }
            surface?.orientation = projection == .flat ? simd_quatf() : pose?.surfaceTurn ?? simd_quatf()
            self.screen = projection == .flat ? screen : nil
            orient()
        } catch {
            Log.player.error("Making the picture's surface failed: \(error, privacy: .public)")
        }
    }

    /// Leaves this much of the real room's light, 1 for all of it; nil where no room is seen.
    ///
    /// By a veil of the app's own. The system's way (`preferredSurroundingsEffect`) darkened
    /// the picture too once the space went back to full immersion, and did not let go of it.
    func dimRoom(to light: Float?) {
        guard let light, light < 1 else {
            veil?.removeFromParent()
            veil = nil
            return
        }
        var material = UnlitMaterial(color: .black)
        material.faceCulling = .none
        material.blending = .transparent(opacity: .init(floatLiteral: 1 - light))
        if let veil {
            veil.model?.materials = [material]
        } else {
            let veil = ModelEntity(mesh: .generateSphere(radius: Self.domeRadius * 1.2), materials: [material])
            pivot.addChild(veil)
            self.veil = veil
        }
    }

    /// Takes the picture away. Where it stood stays: the next one stands there too.
    func clear() {
        surface?.removeFromParent()
        surface = nil
        shape = nil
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
        dimRoom(to: nil)
        scenery.show(nil, geometry: nil)
        isPlaced = false
        pivot.isEnabled = false
    }

    /// Puts the picture where the viewer is and faces now.
    func recenter() {
        placement?.cancel()
        placement = Task { [weak self] in
            _ = await self?.place()
        }
    }

    /// The system recentered the world: its origin is now under the viewer, facing the
    /// way they do. Whatever stood along the old origin the system has brought along
    /// by that alone, and rightly (the user); a picture the app had put elsewhere is
    /// brought to the origin here. Its height stays: it was the viewer's.
    ///
    /// Not by the head's pose: for a moment after the system is done the pose is still
    /// told in the old world, and a picture placed by it stood off by as much as the
    /// viewer had turned (found on the headset: only a second recentering got it
    /// right). Nor is the pose looked at again later: that moved the picture a second
    /// time (the user).
    func recenterOnNewWorld() {
        placement?.cancel()
        pivot.position = [0, pivot.position.y, 0]
        heading = simd_quatf(angle: 0, axis: [0, 1, 0])
        orient()
        pivot.isEnabled = true
        isPlaced = true
    }

    /// Stops a placement that has not happened yet.
    func cancelRecentering() {
        guard isPlaced else { return }
        placement?.cancel()
    }

    /// What the picture stands on, for the log.
    var report: String {
        "root in a scene \(root.scene != nil), pivot enabled \(pivot.isEnabled), placed \(isPlaced), surface \(surface != nil)"
    }

    /// How far across the picture a point of the space lies, 0 at its leading edge and
    /// 1 at its trailing one; for a picture around the viewer, by the direction.
    func fraction(at point: SIMD3<Float>) -> CGFloat {
        guard let surface, let shape else { return 0.5 }
        let local = surface.convert(position: point, from: nil)
        guard let (span, center) = shape.projection.horizontalSpan else { return CGFloat(local.x + 0.5) }
        // By the direction, from the picture's own middle and the way it is turned.
        var angle = Double(atan2(local.x, -local.z)) * 180 / .pi - center
        if angle > 180 { angle -= 360 } else if angle < -180 { angle += 360 }
        return CGFloat(min(max(angle / span + 0.5, 0), 1))
    }

    /// Tips the picture about the viewer, keeping its heading.
    func setTilt(_ angle: Float) {
        let angle = min(max(angle, -Self.tiltLimit, lowestAngle), Self.tiltLimit)
        chosenAngle = abs(angle) < Self.levelSnap ? 0 : angle
        orient()
    }

    /// How far down the picture can go until its lower edge is just over the ground.
    private var lowestAngle: Float {
        guard let screen, let ground = screen.ground, let surface else { return -Self.tiltLimit }
        let distance = screen.distance, half = surface.scale.y / 2
        // The lower edge swings about the eyes, already this far down with the picture level.
        let reach = simd_length(SIMD2(distance, half)), down = atan2(half, distance)
        let room = pivot.position.y - ground - Self.clearance
        return max(down - asin(min(max(room / reach, -1), 1)), -Self.tiltLimit)
    }

    private func orient() {
        pivot.orientation = heading * simd_quatf(angle: angle, axis: [1, 0, 0])
        if let screen, let surface {
            let lift = screen.lift(half: surface.scale.y / 2, eyes: pivot.position.y, tilt: angle)
            surface.position = [0, lift, -screen.distance]
        }
        placeScenery()
    }

    /// Puts what is built around the picture on the real floor under the viewer, facing
    /// as the picture does, and tells it where the picture hangs.
    private func placeScenery() {
        guard let surface, shape?.projection == .flat else { return }
        scenery.root.position = [pivot.position.x, 0, pivot.position.z]
        scenery.root.orientation = heading
        let turn = simd_quatf(angle: angle, axis: [1, 0, 0])
        scenery.place(SceneryScreen(
            center: [0, pivot.position.y, 0] + turn.act(surface.position),
            right: [surface.scale.x / 2, 0, 0], up: turn.act([0, surface.scale.y / 2, 0])
        ))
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
