import SwiftUI

extension View {
    /// The app's own mark of being looked at, in place of the system's glow: a lit
    /// plate with a bright rim comes in behind the view, which grows a little.
    ///
    /// The system draws it, outside the app, which is never told where the eyes are:
    /// all the app does is say what changes.
    func gazeHighlight(in shape: some InsettableShape, scale: CGFloat) -> some View {
        background {
            shape
                .fill(.white.opacity(0.12))
                .overlay { shape.strokeBorder(.white.opacity(0.55), lineWidth: 1.5) }
                .hoverEffect { effect, isActive, _ in
                    effect.opacity(isActive ? 1 : 0)
                }
        }
        .contentShape(.hoverEffect, shape)
        .hoverEffect { effect, isActive, _ in
            effect.scaleEffect(isActive ? scale : 1)
        }
        // The plate and the growing go together, wherever in the view the eyes are.
        .hoverEffectGroup()
    }
}

/// A button of the player's bar: its label on a round target, highlighted the app's way.
struct GazeButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .gazeHighlight(in: Circle(), scale: 1.12)
            .contentShape(Circle())
            .opacity(isEnabled ? (configuration.isPressed ? 0.55 : 1) : 0.35)
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
