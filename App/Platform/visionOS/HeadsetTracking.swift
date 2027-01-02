import ARKit
import QuartzCore

/// Where the viewer's head is, while the immersive space is open.
@MainActor
final class HeadsetTracking {
    private let session = ARKitSession()
    private var world: WorldTrackingProvider?
    private var starting: Task<Void, Never>?

    /// Starts the tracking if it is not running. The system stops it when the app leaves
    /// the foreground, and a provider that was stopped does not run again: a new one is
    /// made.
    func run() async {
        let previous = starting
        let task = Task {
            await previous?.value
            await start()
        }
        starting = task
        await task.value
    }

    /// The head's place and bearing now; nil while it is not tracked (the simulator
    /// hands out the origin, untracked).
    var head: simd_float4x4? {
        guard let anchor = world?.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()), anchor.isTracked else {
            return nil
        }
        return anchor.originFromAnchorTransform
    }

    private func start() async {
        guard WorldTrackingProvider.isSupported, world?.state != .running else { return }
        let world = WorldTrackingProvider()
        do {
            try await session.run([world])
            self.world = world
        } catch {
            Log.player.error("Tracking the headset failed: \(error, privacy: .public)")
            self.world = nil
        }
    }
}
