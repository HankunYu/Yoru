import Foundation

/// What a pinch that moves does to a picture in the space. Sideways it seeks, which is done
/// all the time; up or down it tips the picture, which is done once in a while and so takes
/// a longer way and a straighter one. A hand that has not made itself clear does neither yet:
/// closing the fingers alone moves it some way in any direction.
enum PinchDrag: Equatable {
    case scrub
    case tip

    // In meters of the hand's travel.
    private static let scrubTravel: Float = 0.02
    private static let tipTravel: Float = 0.06
    /// How far off straight up or down a hand may go and still tip: 25 degrees.
    private static let tipSlant: Float = 0.466

    /// - Parameters:
    ///   - right: How far the hand has gone to the viewer's right since the pinch began.
    ///   - up: How far it has gone up.
    init?(right: Float, up: Float) {
        if abs(right) >= Self.scrubTravel, abs(right) >= abs(up) {
            self = .scrub
        } else if abs(up) >= Self.tipTravel, abs(right) <= abs(up) * Self.tipSlant {
            self = .tip
        } else {
            return nil
        }
    }
}
