import Foundation
import RealityKit
import UIKit

/// How many lamps the device can afford at the moment.
enum LightBudget {
    case full, reduced
}

/// Lamps along the edges of the picture, in pairs on opposite edges.
struct StripLayout: Equatable {
    let size: SIMD2<Float>
    let columns: Int
    let rows: Int

    init(size: SIMD2<Float>, budget: LightBudget) {
        self.size = size
        switch budget {
        case .full:
            columns = 12
            rows = 8
        case .reduced:
            // Eight lamps in all, split between the pairs of edges by their length.
            rows = min(3, max(1, Int((4 * size.y / (size.x + size.y)).rounded())))
            columns = 4 - rows
        }
    }

    /// Each lamp's place on the picture, its edge and the length of edge it stands for.
    /// The lamps stand at the centers of equal parts, so that no corner has two.
    func emit(_ add: (SIMD3<Float>, ScreenLightSampler.Edge, Float) -> Void) {
        let dx = size.x / Float(columns), dy = size.y / Float(rows)
        for i in 0..<columns {
            let x = (Float(i) + 0.5) * dx - size.x / 2
            add([x, -size.y / 2, 0], .bottom, dx)
            add([x, size.y / 2, 0], .top, dx)
        }
        for i in 0..<rows {
            let y = (Float(i) + 0.5) * dy - size.y / 2
            add([-size.x / 2, y, 0], .left, dy)
            add([size.x / 2, y, 0], .right, dy)
        }
    }
}

/// Point lights on the edge of the picture, each in the color of the picture beside it.
@MainActor
final class PointStrip {
    let root = Entity()

    // Per meter of edge, so that the number of lamps does not change the brightness.
    private static let lumensPerMeter: Float = 3000
    private static let radius: Float = 0.30
    private static let smoothing = 0.055
    /// The power the picture's linear brightness is raised to. At 1 dark scenes give next to
    /// no light, below it they give more. White stays the same.
    private static let curve: Float = 0.7

    private(set) var lampCount = 0
    private var layout: StripLayout?
    private var strength: Float = 0
    private var samples: [SIMD4<Float>] = []
    private var lastSample = 0.0
    private var lamps: [Entity] = []

    func arrange(_ layout: StripLayout, strength: Float) {
        guard layout != self.layout || strength != self.strength else { return }
        self.layout = layout
        self.strength = strength
        fit()
    }

    /// The next colors are taken as they are, not eased into.
    func resetSmoothing() {
        lastSample = 0
    }

    func clearSamples() {
        samples.removeAll(keepingCapacity: true)
        lastSample = 0
        fit()
    }

    func update(_ colors: [SIMD4<Float>], time: Double) {
        guard time > lastSample else { return }
        if samples.count != colors.count || lastSample == 0 {
            samples = colors
        } else {
            // Smooth in linear space with the same time constant for all channels.
            let mix = Float(1 - exp(-(time - lastSample) / Self.smoothing))
            for i in samples.indices {
                samples[i] += (colors[i] - samples[i]) * mix
            }
        }
        lastSample = time
        fit()
    }

    private func fit() {
        guard let layout, layout.size.min() > 0 else {
            root.isEnabled = false
            lampCount = 0
            return
        }
        var used = 0
        layout.emit { position, edge, length in
            if used == lamps.count { addLamp() }
            let lamp = lamps[used]
            if lamp.position != position { lamp.position = position }
            let (color, brightness) = light(at: position, on: edge, of: layout.size)
            let component = PointLightComponent(
                color: color, intensity: Self.lumensPerMeter * strength * length * brightness,
                attenuationRadius: Self.radius, attenuationFalloffExponent: 2
            )
            if lamp.components[PointLightComponent.self] != component {
                lamp.components.set(component)
            }
            lamp.isEnabled = brightness > 0
            used += 1
        }
        for lamp in lamps.dropFirst(used) { lamp.isEnabled = false }
        lampCount = used
        root.isEnabled = true
    }

    private func addLamp() {
        let lamp = Entity()
        if #available(visionOS 27, *) {
            lamp.components.set(PointLightComponent.SurroundingsLight())
        }
        root.addChild(lamp)
        lamps.append(lamp)
    }

    private func light(at position: SIMD3<Float>, on edge: ScreenLightSampler.Edge, of size: SIMD2<Float>) -> (UIColor, Float) {
        guard !samples.isEmpty else { return (.white, 0) }
        // The samples run from the top left, the picture's y runs up.
        let along = edge.isHorizontal ? 0.5 + position.x / size.x : 0.5 - position.y / size.y
        return lampColor(samples[ScreenLightSampler.index(on: edge, along: along)])
    }

    private func lampColor(_ rgb: SIMD4<Float>) -> (UIColor, Float) {
        let peak = max(rgb.x, rgb.y, rgb.z)
        guard peak.isFinite, peak > 0.001 else { return (.white, 0) }
        // Encode normalized chromaticity for UIColor, keeping energy in intensity. The
        // picture's textures are in Display P3 (`DisplayP3Textures`).
        func channel(_ value: Float) -> CGFloat {
            let c = max(0, value / peak)
            return CGFloat(c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055)
        }
        let color = UIColor(displayP3Red: channel(rgb.x), green: channel(rgb.y), blue: channel(rgb.z), alpha: 1)
        // Red and blue look darker than white at the same peak and get up to 30 % more.
        // Taken at unit peak, so that dark scenes stay dark.
        let luminance = (0.2290 * max(0, rgb.x) + 0.6917 * max(0, rgb.y) + 0.0793 * max(0, rgb.z)) / peak
        // Out in the last steps above black, where there is only noise to raise.
        let fade = min(1, max(0, (peak - 0.001) / 0.004))
        return (color, pow(min(peak, 1), Self.curve) * fade * min(1.30, pow(luminance, -0.12)))
    }
}
