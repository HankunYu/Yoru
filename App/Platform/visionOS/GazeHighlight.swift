import SwiftUI

/// The app's own mark of being looked at: a lit plate with a bright rim comes in behind
/// the view, the rim a moment after the plate, and the view grows a little and settles.
///
/// The system draws it, outside the app, which is never told where the eyes are: all
/// the app does is say what changes. Only the system's own highlight knows the spot
/// looked at; where the view is large enough for that to show, its glow is laid over
/// the plate and follows the eyes across it.
struct GazeHighlight<Plate: InsettableShape>: ViewModifier {
    let shape: Plate
    /// How large the view is while looked at.
    let scale: CGFloat
    /// Whether the system's glow follows the eyes across the plate.
    var followsGaze = false
    /// How large the plate starts out, to open up behind a small view. 1 leaves it.
    var plateStart: CGFloat = 1
    /// How fast it all comes and goes; a small view answers faster.
    var pace: Double = 1
    /// Whether it shows at all: what cannot be used does not answer to being looked at.
    var isOn = true

    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    func body(content: Content) -> some View {
        let reducesMotion = reducesMotion
        let (scale, plateStart, pace, isOn) = (scale, plateStart, pace, isOn)
        content
            .background {
                ZStack {
                    shape
                        .fill(.white.opacity(0.12))
                        .hoverEffect { effect, isActive, _ in
                            effect.animation(Self.plate(isActive, pace)) {
                                $0.opacity(isActive && isOn ? 1 : 0)
                                    .scaleEffect(isActive || reducesMotion ? 1 : plateStart)
                            }
                        }
                    shape
                        .strokeBorder(.white.opacity(0.55), lineWidth: 1.5)
                        .hoverEffect { effect, isActive, _ in
                            effect.animation(Self.rim(isActive, pace)) {
                                $0.opacity(isActive && isOn ? 1 : 0)
                            }
                        }
                }
            }
            .contentShape(.hoverEffect, shape)
            .hoverEffect(.highlight, isEnabled: followsGaze && isOn)
            .hoverEffect { effect, isActive, _ in
                effect.animation(Self.growth(isActive, pace)) {
                    $0.scaleEffect(isActive && isOn && !reducesMotion ? scale : 1)
                }
            }
            // The plate, the rim and the growing go together, wherever in the view the
            // eyes are.
            .hoverEffectGroup()
    }

    // In: the plate at once, the rim after it, the growing with a little spring.
    // Out: a breath later, so that eyes passing over do not make it flicker.
    private static func plate(_ isActive: Bool, _ pace: Double) -> Animation {
        isActive ? .easeOut(duration: 0.10 * pace) : .easeOut(duration: 0.16 * pace).delay(0.045 * pace)
    }

    private static func rim(_ isActive: Bool, _ pace: Double) -> Animation {
        isActive ? .easeOut(duration: 0.14 * pace).delay(0.045 * pace) : .easeOut(duration: 0.16 * pace).delay(0.045 * pace)
    }

    private static func growth(_ isActive: Bool, _ pace: Double) -> Animation {
        isActive ? .spring(duration: 0.22 * pace, bounce: 0.10) : .easeOut(duration: 0.16 * pace).delay(0.045 * pace)
    }
}

/// A button of the player's bar: its label on a round target, highlighted the app's way.
struct GazeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Too small for a glow to wander over: the plate opens up behind it instead.
            .modifier(GazeHighlight(shape: Circle(), scale: 1.12, plateStart: 0.88, pace: 0.7, isOn: isEnabled))
            .contentShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A row to pick: lit the app's way over its whole shape, which is the shape its own
/// background has, so that the light and the row are one outline.
struct GazeRowStyle: ButtonStyle {
    let cornerRadius: CGFloat
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        configuration.label
            .modifier(GazeHighlight(shape: shape, scale: 1.02, followsGaze: true, pace: 0.7, isOn: isEnabled))
            .contentShape(shape)
            .opacity(!isEnabled ? 0.35 : configuration.isPressed ? 0.55 : 1)
    }
}
