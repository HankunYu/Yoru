import SwiftUI

/// Transient feedback for gestures and property changes: one capsule, the same wherever
/// a passing message is said.
struct OSDPill: View {
    let message: OSDMessage

    #if os(visionOS)
    private static let font = Font.callout
    private static let padding = CGSize(width: 20, height: 12)
    #else
    private static let font = Font.subheadline.weight(.semibold)
    private static let padding = CGSize(width: 16, height: 10)
    #endif

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: message.symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 22)
            if let level = message.level {
                Capsule()
                    .fill(.white.opacity(0.25))
                    .frame(width: 96, height: 4)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(.white)
                            .frame(width: 96 * min(max(level, 0), 1), height: 4)
                    }
            }
            Text(message.text)
                .font(Self.font.monospacedDigit())
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Self.padding.width)
        .padding(.vertical, Self.padding.height)
        .floatingSurface(in: .capsule)
    }
}
