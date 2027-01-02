import SwiftUI

extension View {
    /// The translucent surface floating controls sit on: Liquid Glass where the system has
    /// it, a dark material with a hairline edge before iOS 26.
    func surface(in shape: some Shape, isInteractive: Bool = false) -> some View {
        modifier(Surface(shape: shape, isInteractive: isInteractive))
    }

    /// The surface of what floats by itself over a picture or the room. On visionOS that
    /// takes glass: a material shows there only on glass, and is next to nothing over
    /// what RealityKit draws.
    @ViewBuilder
    func floatingSurface(in shape: some InsettableShape) -> some View {
        #if os(visionOS)
        glassBackgroundEffect(in: shape)
        #else
        surface(in: shape)
        #endif
    }

    /// The style of a lone action button on an empty screen.
    @ViewBuilder
    func surfaceButtonStyle() -> some View {
        #if os(visionOS)
        buttonStyle(.bordered)
        #else
        if #available(iOS 26, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
        #endif
    }

    /// The style of a button that is all its label. On visionOS the label says itself what
    /// of it is lit when looked at, by `litWhenLookedAt`: the plain style lights a shape of
    /// its own there, over the label's.
    @ViewBuilder
    func bareButtonStyle() -> some View {
        #if os(visionOS)
        buttonStyle(BareButtonStyle())
        #else
        buttonStyle(.plain)
        #endif
    }
}

private struct Surface<Outline: Shape>: ViewModifier {
    let shape: Outline
    let isInteractive: Bool

    func body(content: Content) -> some View {
        #if os(visionOS)
        // For what lies on a window's glass; see `floatingSurface` for what does not.
        content.background(.regularMaterial, in: shape)
        #else
        if #available(iOS 26, *) {
            content.glassEffect(isInteractive ? .regular.interactive() : .regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay { shape.stroke(.white.opacity(0.14), lineWidth: 0.5) }
                // A material follows the color scheme; surfaces lie over video and are always dark.
                .environment(\.colorScheme, .dark)
        }
        #endif
    }
}

#if os(visionOS)
private struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    /// Lights this, in its own outline, when it is looked at.
    func litWhenLookedAt(in shape: some Shape) -> some View {
        contentShape(.hoverEffect, shape).hoverEffect()
    }

    /// The system's bordered button without the app's accent, which would fill it: white
    /// writing on that pale yellow cannot be read, and the button is not what matters most.
    func quietButton() -> some View {
        buttonStyle(.bordered)
            .tint(.white.opacity(0.2))
    }
}
#endif
