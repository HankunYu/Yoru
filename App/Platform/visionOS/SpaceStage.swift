import ARKit
import QuartzCore
import RealityKit

/// What the immersive space holds: the picture on a screen ahead of the viewer, or on a
/// dome or sphere around them. Anything else that is to stand around the screen later
/// goes under `root` beside it.
@MainActor
final class SpaceStage {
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
    private let session = ARKitSession()
    private var tracking: WorldTrackingProvider?
    private var placement: Task<Void, Never>?

    init() {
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

    /// Centers the pivot on the head and turns it to where the head faces, about the
    /// vertical axis only: the picture's top stays straight up however the head is held.
    /// It does not follow the head afterwards.
    private func place() async {
        // The system stops the session when the app leaves the foreground, and a provider
        // that was stopped does not run again: a new one is started.
        if tracking?.state != .running, WorldTrackingProvider.isSupported {
            let provider = WorldTrackingProvider()
            try? await session.run([provider])
            tracking = provider
        }
        var head: simd_float4x4?
        // The pose is not there in the first moments after the provider starts, and one
        // that is not tracked says nothing (the simulator hands out the origin).
        for _ in 0..<40 where head == nil {
            if let anchor = tracking?.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), anchor.isTracked {
                head = anchor.originFromAnchorTransform
            } else {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        guard !Task.isCancelled else { return }
        if let head {
            let forward = -SIMD3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
            let up = SIMD3(head.columns.1.x, head.columns.1.y, head.columns.1.z)
            // Looking straight up or down, forward has no heading; the top of the head does.
            var heading = SIMD2(forward.x, forward.z)
            if simd_length(heading) < 0.2 { heading = forward.y > 0 ? -SIMD2(up.x, up.z) : SIMD2(up.x, up.z) }
            pivot.position = SIMD3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
            pivot.orientation = simd_quatf(angle: atan2(-heading.x, -heading.y), axis: [0, 1, 0])
        } else {
            // No pose, as in the simulator: about where a standing viewer's head is.
            pivot.position = [0, 1.5, 0]
            pivot.orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        }
        pivot.isEnabled = true
    }
}
