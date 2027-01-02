import simd

/// Tells something that is carried about from something at rest, by where it is from time
/// to time.
struct Carrying {
    /// How far it has to get, in meters: more than it wavers by at rest.
    let least: Float
    private var mark: SIMD3<Float>?

    init(least: Float) { self.least = least }

    /// Takes where it is now, nil when that is not known; whether it got anywhere since it
    /// last did.
    mutating func record(_ place: SIMD3<Float>?) -> Bool {
        guard let place else {
            mark = nil
            return false
        }
        guard let mark else {
            self.mark = place
            return false
        }
        guard simd_distance(mark, place) >= least else { return false }
        self.mark = place
        return true
    }
}

/// A hand that holds something the system's way, thumb on the index finger.
struct PinchingHand {
    // Between the joints at the two tips, which are inside the fingers: closer than this
    // they touch, and farther than that they have let go.
    private static let closed: Float = 0.02, open: Float = 0.035

    private var isClosed = false
    // A hand at rest in the lap may be closed for minutes, and does not get this far.
    private var carrying = Carrying(least: 0.01)

    /// Takes where the tips are, nil when they are not seen; whether the hand carries
    /// something about.
    mutating func record(thumb: SIMD3<Float>?, index: SIMD3<Float>?) -> Bool {
        guard let thumb, let index else {
            isClosed = false
            return carrying.record(nil)
        }
        isClosed = simd_distance(thumb, index) < (isClosed ? Self.open : Self.closed)
        return carrying.record(isClosed ? (thumb + index) / 2 : nil)
    }
}
