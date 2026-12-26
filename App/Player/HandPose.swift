import simd

/// A hand held up in a shape that controls playback.
enum HandPose: Equatable {
    case fist
    case openPalm
}

/// Where the joints of one hand are, as far as telling its pose needs them.
struct HandShape {
    struct Finger {
        var knuckle: SIMD3<Float>
        var tip: SIMD3<Float>
    }

    var wrist: SIMD3<Float>
    /// Index, middle, ring and little finger.
    var fingers: [Finger]

    // How far a fingertip is from the wrist, in lengths of wrist to knuckle: about 2
    // for a straight finger, under 1 for one curled into the palm.
    private static let straight: Float = 1.6
    private static let curled: Float = 1.15

    /// The pose the hand makes for a viewer whose head is at `head`, or nil.
    ///
    /// Only a hand held up counts, pointing the way the top of the head points and in
    /// front of the face: hands at rest, in the lap or on an armrest, curl and open by
    /// themselves. Measured against the head and not the room, so that it holds lying
    /// down as well.
    func pose(head: simd_float4x4) -> HandPose? {
        guard fingers.count == 4 else { return nil }
        let headPosition = SIMD3(head.columns.3.x, head.columns.3.y, head.columns.3.z)
        let up = SIMD3(head.columns.1.x, head.columns.1.y, head.columns.1.z)
        let forward = -SIMD3(head.columns.2.x, head.columns.2.y, head.columns.2.z)
        let palm = fingers[1].knuckle - wrist
        let reach = wrist - headPosition
        guard simd_length(palm) > 0.01, simd_length(reach) > 0.01,
              simd_dot(simd_normalize(palm), up) > 0.5,
              simd_dot(simd_normalize(reach), forward) > 0.3
        else { return nil }

        let extents = fingers.map { simd_distance($0.tip, wrist) / max(simd_distance($0.knuckle, wrist), 0.001) }
        if extents.allSatisfy({ $0 > Self.straight }) { return .openPalm }
        if extents.allSatisfy({ $0 < Self.curled }) { return .fist }
        return nil
    }
}

/// Decides when a pose was meant: held for a moment, and counted once until the hand
/// leaves it.
struct HandPoseWatch {
    static let holdTime = 0.4

    private var pose: HandPose?
    private var since = 0.0
    private var hasFired = false

    /// Takes what a hand shows at `time`; returns a pose the moment it has been held
    /// long enough.
    mutating func record(_ pose: HandPose?, at time: Double) -> HandPose? {
        if pose != self.pose {
            self.pose = pose
            since = time
            hasFired = false
            return nil
        }
        guard let pose, !hasFired, time - since >= Self.holdTime else { return nil }
        hasFired = true
        return pose
    }
}
