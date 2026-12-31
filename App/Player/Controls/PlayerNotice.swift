import SwiftUI

/// What the player says over the picture about a file it cannot play, or cannot read
/// from for now.
struct PlayerNotice: Equatable {
    var symbol: String
    var title: String
    /// Why, where that is known.
    var detail: String?
    /// Whether trying again may help.
    var offersRetry = false
}

/// Shows the model's notice, with a way to try again where the notice offers one.
/// Shows nothing, and takes no touches, while there is none.
struct PlayerNoticeCard: View {
    let model: PlayerModel

    var body: some View {
        ZStack {
            if let notice = model.notice {
                VStack(spacing: 12) {
                    Label(notice.title, systemImage: notice.symbol)
                    if let detail = notice.detail {
                        Text(detail)
                    }
                    if notice.offersRetry {
                        Button("Try Again", systemImage: "arrow.clockwise") { model.retry() }
                            .font(.footnote.weight(.semibold))
                            .surfaceButtonStyle()
                    }
                }
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(14)
                .frame(maxWidth: 420)
                .floatingSurface(in: .rect(cornerRadius: 14))
                // Fades in only. The hosting view takes the card's size, and has none the
                // moment the notice goes: a card still fading out would be drawn around
                // that empty spot, away from where it stood.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .animation(.snappy(duration: 0.2), value: model.notice != nil)
    }
}
