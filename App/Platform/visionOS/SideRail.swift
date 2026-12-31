import SwiftUI

/// A window's buttons on capsules of glass outside its right edge. Each is its symbol
/// alone, in the system's own style and lit the system's way.
///
/// Holds `RailGroup`s. Buttons and menus go into them with their usual labels.
struct SideRail<Groups: View>: View {
    @ViewBuilder let groups: Groups

    var body: some View {
        VStack(spacing: 16) { groups }
            .labelStyle(.iconOnly)
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .buttonBorderShape(.circle)
            .controlSize(.large)
            .padding(.leading, 20)
    }
}

/// Buttons that belong together, on one capsule.
struct RailGroup<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(spacing: 8) { buttons }
            .padding(10)
            .glassBackgroundEffect(in: .capsule)
    }
}
