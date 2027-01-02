import SwiftUI

/// Shows once, over the first picture to look around in, where a drag does what: the
/// corners of the middle, and what the middle and the edges are for.
struct SurroundHint: View {
    /// The middle, in the coordinates of the view this fills.
    let middle: CGRect

    /// Whether it was shown before.
    static var wasShown: Bool {
        get { UserDefaults.standard.bool(forKey: "hasShownSurroundHint") }
        set { UserDefaults.standard.set(newValue, forKey: "hasShownSurroundHint") }
    }

    var body: some View {
        ZStack {
            CornerMarks()
                .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .shadow(color: .black.opacity(0.6), radius: 3)
            VStack(spacing: 6) {
                Text("Middle: drag to look around")
                Text("Edges: seek along the top and bottom, brightness and volume at the sides")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(14)
            // To be read over a white picture too.
            .background(.black.opacity(0.45), in: .rect(cornerRadius: 14))
            .floatingSurface(in: .rect(cornerRadius: 14))
            .padding(16)
        }
        .frame(width: middle.width, height: middle.height)
        .position(x: middle.midX, y: middle.midY)
    }
}

/// The four corners of a rectangle, without its sides.
private struct CornerMarks: Shape {
    private static let length: CGFloat = 26

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for (x, inwardX) in [(rect.minX, Self.length), (rect.maxX, -Self.length)] {
            for (y, inwardY) in [(rect.minY, Self.length), (rect.maxY, -Self.length)] {
                path.move(to: CGPoint(x: x + inwardX, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + inwardY))
            }
        }
        return path
    }
}
