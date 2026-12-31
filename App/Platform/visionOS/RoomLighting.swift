import Foundation
import Metal
import QuartzCore
import RealityKit

/// Lets the picture in the window light the real surfaces near it (visionOS 27).
/// Takes the colors from the frames as they are shown and gives them to the strip.
@MainActor
final class RoomLighting {
    private let host: FrameTargetHost
    private let strip = PointStrip()
    private var geometry: PictureGeometry?
    private var sampler: ScreenLightSampler?
    private var bars = BlackBars()
    private var lastTime = 0.0
    // Colors taken before this belong to another file or to a sampler that is gone.
    private var cutoff = 0.0

    init(host: FrameTargetHost) {
        self.host = host
    }

    func show(strength: Float, budget: LightBudget, geometry: PictureGeometry, size: SIMD2<Float>, anchoredTo anchor: Entity) {
        guard #available(visionOS 27, *) else { return }
        if strip.root.parent !== anchor || self.geometry != geometry {
            stop()
            do {
                try sample(geometry)
            } catch {
                Log.player.error("Screen lighting unavailable: \(error, privacy: .public)")
                Log.scene("Lighting setup failed: \(error)")
                return
            }
            self.geometry = geometry
            anchor.addChild(strip.root)
        }
        let count = strip.lampCount
        strip.arrange(StripLayout(size: size, budget: budget), strength: strength)
        if strip.lampCount != count {
            Log.scene("Screen lighting: \(strip.lampCount) lamps, size \(size), strength \(strength)")
        }
    }

    /// A disappearing scene can finish its update after the new one has taken over.
    func detach(from anchor: Entity) {
        if strip.root.parent === anchor { stop() }
    }

    func stop() {
        strip.root.removeFromParent()
        host.setSampler(nil)
        sampler = nil
        geometry = nil
        clear()
    }

    /// The same frame is shown in another way.
    func refresh() {
        if geometry != nil { host.refreshLight() }
    }

    func fileChanged() {
        clear()
    }

    func playbackRestarted(paused: Bool) {
        guard geometry != nil else { return }
        // A paused seek may supply only one frame, before the restart event.
        strip.resetSmoothing()
        if paused { host.refreshLight() }
    }

    private func clear() {
        cutoff = CACurrentMediaTime()
        lastTime = 0
        bars = BlackBars()
        sampler?.leaveOut(bars)
        strip.clearSamples()
    }

    private func sample(_ geometry: PictureGeometry) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw CocoaError(.featureUnsupported) }
        let sampler = try ScreenLightSampler(device: device, geometry: geometry) { [weak self] reading, time in
            self?.update(reading, at: time)
        }
        self.sampler = sampler
        host.setSampler(sampler)
    }

    private func update(_ reading: ScreenLightSampler.Reading, at time: Double) {
        guard geometry != nil, time >= cutoff, time > lastTime else { return }
        lastTime = time
        strip.update(reading.colors, time: time)
        if bars.update(reading.barDepths, at: time) {
            Log.scene("Screen lighting: black bars of \(bars.vertical) above and below, \(bars.horizontal) at the sides")
            sampler?.leaveOut(bars)
            // There may be no further frame while the file is paused.
            host.refreshLight()
        }
    }
}
