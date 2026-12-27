import SwiftUI

// The controls of a settings page as the headset has them: drawn by the app, so that
// each is lit the app's own way (`GazeHighlight`) and none of them by the system's.
// What they are to the system stays what it was: a toggle is still a `Toggle`, with a
// style; a slider and a choice say what they are to accessibility.

/// A switch as a picture: told by where its knob is, and by its color only besides.
struct GazeSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.white.opacity(0.24)))
            .frame(width: 52, height: 30)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .padding(3)
            }
            .animation(.snappy(duration: 0.18), value: isOn)
    }
}

/// A toggle as one row to pinch: its label, its state in words, and the switch. The
/// row's plate reaches a little beyond its writing on both sides, so that the writing
/// stays in line with the rows about it.
struct GazeToggleStyle: ToggleStyle {
    static let bleed: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 12)
                Text(configuration.isOn ? "On" : "Off")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                GazeSwitch(isOn: configuration.isOn)
            }
            .padding(.horizontal, Self.bleed)
            .padding(.vertical, 6)
            .frame(minHeight: 60)
        }
        .buttonStyle(GazePlateStyle(cornerRadius: 18))
        .padding(.horizontal, -Self.bleed)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? Text("On") : Text("Off"))
    }
}

/// The marks of the one chosen among several: a brighter plate, a rim, and heavier
/// writing, with a tick wherever the thing itself puts one. Never by color, and not
/// the look of being looked at.
struct ChosenPlate: ViewModifier {
    let isChosen: Bool
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .fontWeight(isChosen ? .bold : .medium)
            .background(.white.opacity(isChosen ? 0.22 : 0.08), in: shape)
            .overlay {
                shape.strokeBorder(.white.opacity(isChosen ? 0.85 : 0), lineWidth: 1.5)
            }
            .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// One of a few values to choose, by its name alone.
struct GazeOption: View {
    let title: String
    let isChosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                }
                Text(title)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 60)
            .modifier(ChosenPlate(isChosen: isChosen))
        }
        .buttonStyle(GazePlateStyle(cornerRadius: 18, isChosen: isChosen))
    }
}

/// A few values side by side, one of them chosen: what a menu or a segmented control
/// is elsewhere.
struct GazeChoice<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.value) { option in
                GazeOption(title: option.title, isChosen: option.value == selection) {
                    selection = option.value
                }
            }
        }
    }
}

/// A slider. A pinch anywhere on it moves the value from where it is by the hand's
/// travel: the pinch is not aimed at a spot, so the value does not jump to it. Looked
/// at, the knob grows and the track brightens.
struct GazeSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    @State private var origin: Double?
    private static let knob: CGFloat = 24

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double) {
        _value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        GeometryReader { geometry in
            let travel = max(geometry.size.width - Self.knob, 1)
            let span = range.upperBound - range.lowerBound
            let fraction = span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(height: 6)
                    .hoverEffect { effect, isActive, _ in
                        effect.animation(.easeOut(duration: 0.1)) { $0.opacity(isActive ? 1.6 : 1) }
                    }
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: Self.knob / 2 + travel * fraction, height: 6)
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(width: Self.knob, height: Self.knob)
                    .scaleEffect(origin == nil ? 1 : 1.2)
                    .hoverEffect { effect, isActive, _ in
                        effect.animation(.spring(duration: 0.16, bounce: 0.1)) { $0.scaleEffect(isActive ? 1.2 : 1) }
                    }
                    .offset(x: travel * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .contentShape(.hoverEffect, Rectangle())
            .hoverEffect { effect, _, _ in effect }
            .hoverEffectGroup()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let start = origin ?? value
                        origin = start
                        let moved = start + drag.translation.width / travel * span
                        let stepped = step > 0 ? (moved / step).rounded() * step : moved
                        value = min(max(stepped, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in origin = nil }
            )
            .animation(.snappy(duration: 0.15), value: origin != nil)
        }
        .frame(height: 44)
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: step)
        }
    }
}
