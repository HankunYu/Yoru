import ARKit
import QuartzCore

/// What the headset tells of the viewer while the immersive space is open: where the
/// head is, and, when asked for and allowed, the hands.
@MainActor
final class HeadsetTracking {
    /// Whether the hands are to be followed. Takes effect with the next `run`.
    var followsHands = false

    private let session = ARKitSession()
    private var world: WorldTrackingProvider?
    private var hands: HandTrackingProvider?
    private var starting: Task<Void, Never>?

    /// Starts what is wanted and not running. The system stops everything when the app
    /// leaves the foreground, and a provider that was stopped does not run again: new
    /// ones are made.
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

    /// The hands as they move; nil when they are not followed.
    var handUpdates: AnchorUpdateSequence<HandAnchor>? {
        hands?.state == .running ? hands?.anchorUpdates : nil
    }

    private func start() async {
        var wantsHands = followsHands && HandTrackingProvider.isSupported
        if wantsHands {
            wantsHands = await session.requestAuthorization(for: [.handTracking])[.handTracking] == .allowed
        }
        let worldRuns = world?.state == .running || !WorldTrackingProvider.isSupported
        let handsRun = hands?.state == .running
        guard !worldRuns || wantsHands != handsRun else { return }

        let world = WorldTrackingProvider.isSupported ? WorldTrackingProvider() : nil
        let hands = wantsHands ? HandTrackingProvider() : nil
        let providers = ([world, hands] as [(any DataProvider)?]).compactMap { $0 }
        guard !providers.isEmpty else { return }
        do {
            try await session.run(providers)
            self.world = world
            self.hands = hands
        } catch {
            Log.player.error("Tracking the headset failed: \(error, privacy: .public)")
            self.world = nil
            self.hands = nil
        }
    }
}

extension HandShape {
    /// The shape of a tracked hand, in the space's coordinates.
    init?(_ anchor: HandAnchor) {
        guard anchor.isTracked, let skeleton = anchor.handSkeleton else { return nil }
        func position(_ name: HandSkeleton.JointName) -> SIMD3<Float>? {
            let joint = skeleton.joint(name)
            guard joint.isTracked else { return nil }
            let transform = anchor.originFromAnchorTransform * joint.anchorFromJointTransform
            return SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
        }
        let names: [(HandSkeleton.JointName, HandSkeleton.JointName)] = [
            (.indexFingerKnuckle, .indexFingerTip), (.middleFingerKnuckle, .middleFingerTip),
            (.ringFingerKnuckle, .ringFingerTip), (.littleFingerKnuckle, .littleFingerTip),
        ]
        guard let wrist = position(.wrist) else { return nil }
        var fingers: [Finger] = []
        for (knuckle, tip) in names {
            guard let knuckle = position(knuckle), let tip = position(tip) else { return nil }
            fingers.append(Finger(knuckle: knuckle, tip: tip))
        }
        self.init(wrist: wrist, fingers: fingers)
    }
}
