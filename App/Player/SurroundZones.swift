import CoreGraphics

/// Where a drag over a picture to look around in does what. It turns the view, except
/// along the edges, each of which keeps the one thing a flat picture has there: across
/// the upper and lower band it seeks, up and down the sides it is brightness and volume.
/// The corners have both.
///
/// A side does not seek: a thumb that comes in from the edge to turn the view would jump
/// to another place in the file.
struct SurroundZones: Equatable {
    enum Action: Equatable {
        case turn
        case scrub
        case slide(isLeftHalf: Bool)
    }

    /// Drags that start this close to the top or bottom of the display belong to the system.
    static let systemInset: CGFloat = 28

    // The share of the picture an edge takes: a thumb wide at least, and no wider than
    // the thumb of a hand holding a phone lying across reaches.
    private static let share: CGFloat = 0.12
    private static let widths: ClosedRange<CGFloat> = 44...80

    /// What takes drags at all.
    let area: CGRect
    /// The part where every drag turns the view.
    let middle: CGRect

    /// - Parameters:
    ///   - picture: Where the picture is, in the display's coordinates.
    ///   - display: The whole display's bounds.
    init(picture: CGRect, in display: CGRect) {
        area = picture.intersection(display.insetBy(dx: 0, dy: Self.systemInset))
        middle = area.insetBy(dx: Self.width(of: area.width), dy: Self.width(of: area.height))
    }

    private static func width(of length: CGFloat) -> CGFloat {
        min(max(length * share, widths.lowerBound), widths.upperBound)
    }

    /// What a drag does for as long as it lasts, by where the finger came down and the
    /// way it went first.
    func action(from start: CGPoint, isHorizontal: Bool) -> Action {
        if isHorizontal {
            return start.y < middle.minY || start.y > middle.maxY ? .scrub : .turn
        }
        return start.x < middle.minX || start.x > middle.maxX ? .slide(isLeftHalf: start.x < area.midX) : .turn
    }
}
