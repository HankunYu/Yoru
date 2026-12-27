import SwiftUI

/// The app's own mark of being looked at, the same everywhere: a lit plate comes in
/// behind the view at once, and a thin rim a moment after it, so that eyes passing
/// over light the plate alone and eyes that rest get the rim as well.
///
/// The system draws it, outside the app, which is never told where the eyes are: all
/// the app does is say what changes. Nothing of the system's own highlight is used.
///
/// It comes in two sizes. What is a row, a tile or a page target keeps its place and
/// its writing still: only the plate and the rim show. A small round button has too
/// little of either to be seen, and grows a little as well.
struct GazeHighlight<Plate: InsettableShape>: ViewModifier {
    enum Target {
        /// A row, a tile, a chip: large enough to be lit by its plate alone.
        case plate
        /// A small round button.
        case round
    }

    let shape: Plate
    var target = Target.plate
    /// The one chosen among several has a plate and a rim of its own that stay: being
    /// looked at lays no second rim about it, only a little more light.
    var isChosen = false
    /// Whether it shows at all: what cannot be used does not answer to being looked at.
    var isOn = true

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func body(content: Content) -> some View {
        let reducesMotion = reducesMotion
        let isOn = isOn
        let isRound = target == .round
        let fill = isRound ? 0.15 : isChosen ? 0.065 : 0.09
        let rim = isRound ? 0.42 : isChosen ? 0 : 0.32
        content
            .background {
                ZStack {
                    shape
                        .fill(.white.opacity(fill))
                        .hoverEffect { effect, isActive, _ in
                            effect.animation(Self.plate(isActive)) {
                                $0.opacity(isActive && isOn ? 1 : 0)
                                    // A round one opens up behind its symbol.
                                    .scaleEffect(isActive || reducesMotion || !isRound ? 1 : 0.88)
                            }
                        }
                    shape
                        .strokeBorder(.white.opacity(rim), lineWidth: 1)
                        .hoverEffect { effect, isActive, _ in
                            effect.animation(Self.rim(isActive, isRound)) {
                                $0.opacity(isActive && isOn ? 1 : 0)
                            }
                        }
                }
            }
            .contentShape(.hoverEffect, shape)
            .hoverEffect { effect, isActive, _ in
                effect.animation(Self.growth(isActive)) {
                    $0.scaleEffect(isActive && isOn && isRound && !reducesMotion ? 1.08 : 1)
                }
            }
            // The plate, the rim and the growing go together, wherever in the view the
            // eyes are.
            .hoverEffectGroup()
    }

    // In: the plate at once, the rim after it. Out: a breath later, so that eyes
    // passing over do not make it flicker.
    private static func plate(_ isActive: Bool) -> Animation {
        isActive ? .easeOut(duration: 0.085) : .easeOut(duration: 0.095).delay(0.015)
    }

    private static func rim(_ isActive: Bool, _ isRound: Bool) -> Animation {
        isActive ? .easeOut(duration: 0.095).delay(isRound ? 0.04 : 0.09) : .easeOut(duration: 0.095).delay(0.015)
    }

    private static func growth(_ isActive: Bool) -> Animation {
        isActive ? .spring(duration: 0.16, bounce: 0.10) : .easeOut(duration: 0.1).delay(0.015)
    }
}

/// A small round button: its label on a round target, lit and grown a little.
struct GazeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(GazeHighlight(shape: Circle(), target: .round, isOn: isEnabled))
            .contentShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// Anything else to pinch: lit over its own shape, which is the shape its own
/// background has, so that the light and the thing are one outline.
struct GazePlateStyle<Plate: InsettableShape>: ButtonStyle {
    let shape: Plate
    var isChosen = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(GazeHighlight(shape: shape, isChosen: isChosen, isOn: isEnabled))
            .contentShape(shape)
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

extension GazePlateStyle where Plate == RoundedRectangle {
    /// A row or a tile with rounded corners.
    init(cornerRadius: CGFloat, isChosen: Bool = false) {
        self.init(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), isChosen: isChosen)
    }
}
