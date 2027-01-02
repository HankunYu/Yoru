import SwiftUI

/// Says, as an HDR video starts in the window, that it is better watched in the space:
/// in a room the display has little left above white (the user, on the headset). Stands
/// over the window, clear of the picture, and leaves by itself.
struct HDRTip: View {
    let coordinator: PlaybackCoordinator

    /// Long enough to read and to act on.
    private static let stay: Duration = .seconds(10)

    var body: some View {
        VStack(spacing: 16) {
            Label("Watching HDR video in the immersive space is recommended, for the right contrast.", systemImage: "sun.max")
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Button("Don't Show Again") { coordinator.endHDRTip(forGood: true) }
                Button("Watch in the Space") { coordinator.setPlace(.space) }
            }
            // White writing is not to be read on the app's own light tint.
            .buttonStyle(.bordered)
            .tint(.white.opacity(0.25))
        }
        .padding(24)
        .glassBackgroundEffect(in: .rect(cornerRadius: 30))
        .task {
            try? await Task.sleep(for: Self.stay)
            if !Task.isCancelled { coordinator.endHDRTip() }
        }
    }
}
