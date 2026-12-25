import SwiftUI

extension View {
    /// The translucent surface floating controls sit on: Liquid Glass where the system has
    /// it, a dark material with a hairline edge before iOS 26.
    func surface(in shape: some Shape, isInteractive: Bool = false) -> some View {
        modifier(Surface(shape: shape, isInteractive: isInteractive))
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
}

private struct Surface<Outline: Shape>: ViewModifier {
    let shape: Outline
    let isInteractive: Bool

    func body(content: Content) -> some View {
        #if os(visionOS)
        // A material that reads against a room as well as against video.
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
