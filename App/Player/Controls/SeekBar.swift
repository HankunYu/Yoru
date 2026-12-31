import SwiftUI

/// A thin seek bar that thickens while held. Reports drag positions continuously and
/// the end of the drag separately, so the owner can seek coarsely first and exactly last.
///
/// A drag moves the position from where it is by the distance the finger travels, a full
/// bar's width being the whole duration. It does not jump to the finger: the finger
/// covers the spot it presses, so the jump could not be aimed.
struct SeekBar: View {
    let position: Double
    let duration: Double
    /// The time up to which the file is buffered; shown as a lighter stretch of the track.
    var bufferedEnd: Double = 0
    /// Times marked on the track: where chapters begin.
    var marks: [Double] = []
    /// How tall the area is that takes the drag.
    var height: CGFloat = 32
    let onScrub: (Double) -> Void
    let onScrubEnded: () -> Void

    /// Called when the bar is taken hold of and when it is let go, moved or not.
    var onHoldChanged: ((Bool) -> Void)?

    /// Whether the bar is held: from the first touch until the gesture is over.
    @GestureState private var isHeld = false
    #if os(visionOS)
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    #endif
    /// Where the drag in progress began: the position then and the bar's width then, so
    /// neither the scrubbing itself nor a layout change moves the reference.
    @State private var origin: (position: Double, width: CGFloat)?

    private var fraction: Double {
        duration > 0 ? min(max(position / duration, 0), 1) : 0
    }

    private var bufferedFraction: Double {
        duration > 0 ? min(max(bufferedEnd / duration, 0), 1) : 0
    }

    #if os(visionOS)
    // How thick the track is seen: at rest, looked at, and held. One at a time, the
    // hold before the eyes: held, it is the same wherever the eyes go.
    private static let thickness: (rest: CGFloat, looked: CGFloat, held: CGFloat) = (6, 8, 10)
    // How large the handle is: at rest, and held.
    private static let handle: (rest: CGFloat, held: CGFloat) = (12, 16)

    /// The track as a band of the full thickness, of which a capsule about its middle
    /// line is seen: thinner at rest, thicker while looked at, whole while held. The
    /// system cuts it, since the app is not told of the eyes; nothing is stretched, so
    /// the ends stay round and the chapter marks as wide as they are.
    private func track(width: CGFloat) -> some View {
        let isHeld = isHeld
        let reducesMotion = reducesMotion
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(.white.opacity(isHeld ? 0.42 : 0.3))
            // Brighter while looked at; held, the base is brighter by itself.
            Rectangle()
                .fill(.white.opacity(0.1))
                .hoverEffect { effect, isActive, _ in
                    effect.animation(.easeOut(duration: 0.08)) { $0.opacity(isActive && !isHeld ? 1 : 0) }
                }
            if bufferedFraction > fraction {
                Rectangle()
                    .fill(.white.opacity(0.35))
                    .frame(width: width * bufferedFraction)
            }
            ForEach(marks.filter { $0 > 0 && $0 < duration }, id: \.self) { mark in
                Rectangle()
                    .fill(.black.opacity(0.55))
                    .frame(width: 2)
                    .offset(x: width * mark / duration - 1)
            }
            .zIndex(1)
            Rectangle()
                .fill(Theme.accent)
                .frame(width: max(width * fraction, 0))
        }
        .frame(height: Self.thickness.held)
        .hoverEffect { effect, isActive, proxy in
            let seen = isHeld ? Self.thickness.held : isActive ? Self.thickness.looked : Self.thickness.rest
            return effect.animation(reducesMotion ? nil : .easeOut(duration: isActive ? 0.12 : 0.1).delay(isActive ? 0 : 0.025)) {
                $0.clipShape(Capsule().size(width: proxy.size.width, height: seen, anchor: .center))
            }
        }
        // The handle marks the place by its shape, for whom the colors of the two parts do
        // not tell them apart. Held it grows; it does not answer to the eyes.
        .overlay(alignment: .leading) {
            Circle()
                .fill(.white)
                .overlay { Circle().strokeBorder(.black.opacity(0.45), lineWidth: 1) }
                .frame(width: Self.handle.held, height: Self.handle.held)
                .scaleEffect(isHeld ? 1 : Self.handle.rest / Self.handle.held)
                .offset(x: width * fraction - Self.handle.held / 2)
                .animation(.easeOut(duration: 0.08), value: isHeld)
                .allowsHitTesting(false)
        }
    }
    #else
    private func track(width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Capsule()
                .fill(.white.opacity(0.22))
            // Drawn from the start; the played part covers all but what lies ahead.
            if bufferedFraction > fraction {
                Rectangle()
                    .fill(.white.opacity(0.35))
                    .frame(width: width * bufferedFraction)
            }
            // Chapter starts as gaps in the track; the very beginning needs none.
            ForEach(marks.filter { $0 > 0 && $0 < duration }, id: \.self) { mark in
                Rectangle()
                    .fill(.black.opacity(0.55))
                    .frame(width: 2)
                    .offset(x: width * mark / duration - 1)
            }
            .zIndex(1)
            Rectangle()
                .fill(Theme.accent)
                .frame(width: max(width * fraction, 0))
        }
        .frame(height: isHeld ? 10 : 4)
        // Everything is cut to the track's shape: a fill narrower than the track is
        // tall, or a mark near an end, would otherwise poke out of the rounded caps.
        .clipShape(.capsule)
    }
    #endif

    private func endScrub() {
        guard origin != nil else { return }
        origin = nil
        onScrubEnded()
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            track(width: width)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                #if os(visionOS)
                // Anywhere in the area that takes the pinch counts as looking at the track.
                .contentShape(.hoverEffect, Rectangle())
                .hoverEffect { effect, _, _ in effect }
                .hoverEffectGroup()
                #endif
                .gesture(
                    // Global coordinates: the bar may shift under the finger while it is dragged.
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        // Held from the first touch, and let go by itself however the
                        // gesture ends, a cancelled one included.
                        .updating($isHeld) { _, isHeld, _ in isHeld = duration > 0 && width > 0 }
                        .onChanged { value in
                            guard duration > 0, width > 0 else { return }
                            // A touch that has not moved is not a scrub yet.
                            guard origin != nil || abs(value.translation.width) >= 1 else { return }
                            let origin = origin ?? (position, width)
                            self.origin = origin
                            let offset = value.translation.width / origin.width * duration
                            onScrub(min(max(origin.position + offset, 0), duration))
                        }
                )
                .onChange(of: isHeld) { _, isHeld in
                    onHoldChanged?(isHeld)
                    if !isHeld { endScrub() }
                }
                // Taken away while held, the bar is not told that the gesture is over: the
                // film would stay paused where the drag had left it.
                .onDisappear {
                    onHoldChanged?(false)
                    endScrub()
                }
                #if !os(visionOS)
                .animation(.snappy(duration: 0.18), value: isHeld)
                #endif
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(PlayerModel.format(time: position))
        .accessibilityAdjustableAction { direction in
            let step = direction == .increment ? 10.0 : -10.0
            onScrub(min(max(position + step, 0), duration))
            onScrubEnded()
        }
    }
}
