import Foundation

/// How large a flat picture's screen is in the space and where it hangs, in meters.
struct ScreenFit: Equatable {
    /// How much higher than wide the room for a picture is.
    private static let shape: Float = 0.725 / 1.3

    /// How far ahead of the viewer it hangs.
    var distance: Float
    /// The room the picture is fitted into.
    var width: Float
    var height: Float { width * Self.shape }
    /// How high over the real floor the ground lies that it must stay clear of, if any.
    var ground: Float?
    /// How high its lower edge is once the screen has grown to stand there.
    private var foot: Float?

    /// A screen of a fixed size, as large to the eye at any distance.
    init(distance: Float, ground: Float? = nil) {
        self.distance = distance
        self.ground = ground
        width = distance * 1.3
    }

    // MARK: - Where there is room to grow

    static let usualWidth: Float = 6.5
    static let widths: ClosedRange<Float> = 4...40
    private static let usualDistance: Float = 5, farthest: Float = 22

    /// A screen as wide as the viewer has made it. Growing, it goes further away, so that it
    /// looks a little wider and a great deal larger. Smaller than usual it stays where it is.
    init(grownTo width: Float, foot: Float) {
        self.width = width
        self.foot = foot
        let part = max(width - Self.usualWidth, 0) / (Self.widths.upperBound - Self.usualWidth)
        distance = Self.usualDistance + part * (Self.farthest - Self.usualDistance)
    }

    /// The width that a pull to this one leads to: within the limits, and the usual one when
    /// close to it, which is the one that has to be found again.
    static func width(pulledTo width: Float) -> Float {
        abs(width / usualWidth - 1) < 0.06 ? usualWidth : min(max(width, widths.lowerBound), widths.upperBound)
    }

    /// How far over the eyes the middle of the picture hangs, for eyes this high over the
    /// floor. A picture of the usual size is level with them. One that has grown would go
    /// into the ground: its lower edge stays over it, and the rest grows upwards.
    ///
    /// Tipped up for a viewer who lies, it comes to face them again.
    func lift(half: Float, eyes: Float, tilt: Float) -> Float {
        guard let foot, width > Self.usualWidth else { return 0 }
        // For eyes too low for even the usual size the ground makes room, as it does then.
        let level = max(eyes, foot + half * Self.usualWidth / width)
        let upright = 1 - min(max(tilt / (.pi / 4), 0), 1)
        return max(foot + half - level, 0) * upright
    }
}
