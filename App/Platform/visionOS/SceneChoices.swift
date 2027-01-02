import SwiftUI

/// What the bar's scene button opens: the places a flat picture can be watched in, each as
/// a picture of it. The window is the first of them, so that the way out of the space is
/// where the way in was. A row and not a page: it covers only the foot of the picture.
///
/// Under it, while the picture is in the window, the light it throws on the room, which is
/// what is around it there.
///
/// For a picture around the viewer that leaves a part open, what is seen there: black, or
/// the real room, and how bright the room may be.
struct SceneChoices: View {
    let coordinator: PlaybackCoordinator
    let close: () -> Void

    private static let tile = CGSize(width: 156, height: 98)
    private static let gap: CGFloat = 16
    private static let margin: CGFloat = 20
    /// With more places than these the row scrolls, and the one cut in half says so.
    private static let shownAtOnce: CGFloat = 4.5

    var body: some View {
        Group {
            if coordinator.presentation.isImmersive {
                openings
            } else {
                places
            }
        }
        .padding(.vertical, Self.margin)
        // As the bar's own glass: the names are white, and a bright picture shows through.
        .background { Color.black.opacity(PlayerBar.shade).ignoresSafeArea() }
    }

    private var places: some View {
        VStack(spacing: 18) {
            ScrollViewReader { row in
                ScrollView(.horizontal) {
                    HStack(spacing: Self.gap) {
                        place("Window", nil)
                        ForEach(Surroundings.allCases) { place($0.name, $0) }
                    }
                }
                .contentMargins(.horizontal, Self.margin, for: .scrollContent)
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                .onAppear { row.scrollTo(coordinator.watchedIn, anchor: .center) }
            }
            if #available(visionOS 27, *), coordinator.watchedIn == nil {
                ScreenLightingRow(coordinator: coordinator)
                    .padding(.horizontal, Self.margin)
            }
        }
        .frame(width: width)
    }

    /// Stays open while one is chosen: the bar stays where it is, and the brightness under
    /// them is the next thing to set.
    private var openings: some View {
        VStack(spacing: 18) {
            HStack(spacing: Self.gap) {
                opening("Black", showsRoom: false)
                opening("Real Room", showsRoom: true)
            }
            RoomBrightnessRow(coordinator: coordinator)
                .padding(.horizontal, Self.margin)
        }
        .frame(width: 460)
    }

    private var width: CGFloat {
        let count = min(CGFloat(1 + Surroundings.allCases.count), Self.shownAtOnce)
        return count * Self.tile.width + (count.rounded(.up) - 1) * Self.gap + 2 * Self.margin
    }

    private func place(_ name: LocalizedStringKey, _ surroundings: Surroundings?) -> some View {
        let isChosen = coordinator.watchedIn == surroundings
        return tile(name, isChosen: isChosen) {
            // First, while the bar it hangs from is there: with the picture's place the
            // bar goes over to another.
            close()
            if !isChosen { coordinator.watch(in: surroundings) }
        } picture: {
            ScenePicture(surroundings: surroundings)
        }
        .id(surroundings)
    }

    private func opening(_ name: LocalizedStringKey, showsRoom: Bool) -> some View {
        tile(name, isChosen: coordinator.showsRoom == showsRoom) {
            coordinator.showsRoom = showsRoom
        } picture: {
            OpeningPicture(showsRoom: showsRoom)
        }
    }

    private func tile(
        _ name: LocalizedStringKey, isChosen: Bool, action: @escaping () -> Void, @ViewBuilder picture: () -> some View
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button(action: action) {
            VStack(spacing: 8) {
                picture()
                    .frame(width: Self.tile.width, height: Self.tile.height)
                    .clipShape(shape)
                    .choiceMark(isChosen, in: shape)
                    .contentShape(.hoverEffect, shape)
                    .hoverEffect()
                Text(name)
                    .font(.subheadline)
                    .fontWeight(isChosen ? .bold : .medium)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(width: Self.tile.width)
            .contentShape(.interaction, Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// The viewer's room, as the scenes' pictures draw it.
private struct RoomPicture: View {
    var body: some View {
        LinearGradient(colors: [Color(white: 0.5), Color(white: 0.36)], startPoint: .top, endPoint: .bottom)
    }
}

/// A picture around the viewer, seen from inside, with what it leaves open at its sides.
private struct OpeningPicture: View {
    let showsRoom: Bool

    var body: some View {
        ZStack {
            if showsRoom { RoomPicture() } else { Color.black }
            Dome()
                .fill(LinearGradient(colors: [Color(white: 0.86), Color(white: 0.66)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(showsRoom ? 0.35 : 0), radius: 5)
        }
    }

    /// As high as there is room, its two edges bent around the viewer.
    private struct Dome: Shape {
        func path(in rect: CGRect) -> Path {
            let side = rect.width * 0.14, bend = rect.width * 0.1
            var path = Path()
            path.move(to: CGPoint(x: rect.minX + side, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - side, y: rect.minY))
            path.addQuadCurve(
                to: CGPoint(x: rect.maxX - side, y: rect.maxY), control: CGPoint(x: rect.maxX - side - bend, y: rect.midY)
            )
            path.addLine(to: CGPoint(x: rect.minX + side, y: rect.maxY))
            path.addQuadCurve(
                to: CGPoint(x: rect.minX + side, y: rect.minY), control: CGPoint(x: rect.minX + side + bend, y: rect.midY)
            )
            return path
        }
    }
}

/// A place with its screen: rendered from the scenery itself, or where there is nothing
/// built, drawn.
private struct ScenePicture: View {
    /// Nil for the window in the viewer's room.
    let surroundings: Surroundings?

    var body: some View {
        if let picture = surroundings?.picture {
            Image(picture)
                .resizable()
                .scaledToFill()
        } else {
            GeometryReader { proxy in
                let screen = RoundedRectangle(cornerRadius: surroundings == nil ? 6 : 0, style: .continuous)
                ZStack {
                    if surroundings == nil {
                        RoomPicture()
                    } else {
                        Color.black
                    }
                    screen
                        .fill(Color(white: surroundings == nil ? 0.8 : 0.66))
                        .frame(width: proxy.size.width * 0.56, height: proxy.size.width * 0.56 * 9 / 16)
                        .shadow(color: .black.opacity(surroundings == nil ? 0.35 : 0), radius: 5, y: 2)
                }
            }
        }
    }
}

/// The light the picture throws on the real room: whether, and how much.
@available(visionOS 27, *)
private struct ScreenLightingRow: View {
    @Bindable var coordinator: PlaybackCoordinator

    var body: some View {
        SceneSlider(
            name: "Screen Lighting", symbol: "lightbulb", value: $coordinator.lightStrength, range: 0.1...3, step: 0.1,
            isEnabled: coordinator.screenLighting
        ) {
            Toggle("Screen Lighting", isOn: $coordinator.screenLighting)
                .labelsHidden()
                .tint(Theme.accent)
        }
    }
}

/// How bright the real room is beside the picture. Dimmed, not gone, where there is no room
/// to be seen, so that nothing moves.
private struct RoomBrightnessRow: View {
    @Bindable var coordinator: PlaybackCoordinator

    var body: some View {
        SceneSlider(
            name: "Room Brightness", symbol: "sun.max", value: $coordinator.roomBrightness,
            range: PlaybackCoordinator.roomBrightnessRange, step: 0.05, isEnabled: coordinator.showsRoom
        ) {}
    }
}

/// One thing to set about a scene, in a line under the pictures.
private struct SceneSlider<Value: BinaryFloatingPoint, Trailing: View>: View where Value.Stride: BinaryFloatingPoint {
    let name: LocalizedStringKey
    let symbol: String
    @Binding var value: Value
    let range: ClosedRange<Value>
    let step: Value.Stride
    let isEnabled: Bool
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .accessibilityHidden(true)
            Text(name)
                .fixedSize()
            Slider(value: $value, in: range, step: step) {
                Text(name)
            }
            .labelsHidden()
            .disabled(!isEnabled)
            Text(Double(value).formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit()
                .foregroundStyle(isEnabled ? .primary : .secondary)
                .frame(width: 58, alignment: .trailing)
            trailing
        }
        .padding(.horizontal, 18)
        .frame(height: 64)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 20, style: .continuous))
    }
}

extension View {
    /// Marks what is chosen among pictures: a rim and a tick, and never color.
    func choiceMark(_ isChosen: Bool, in shape: some InsettableShape) -> some View {
        overlay { shape.strokeBorder(.white.opacity(isChosen ? 0.85 : 0), lineWidth: 2) }
            .overlay(alignment: .topTrailing) {
                if isChosen {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.black.opacity(0.75), .white)
                        .padding(8)
                }
            }
    }
}
