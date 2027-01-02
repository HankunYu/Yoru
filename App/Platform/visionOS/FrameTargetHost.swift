import Foundation
import Libmpv
import Metal
import QuartzCore
import RealityKit

/// Reads a frame on its way to being shown: for the light it throws.
protocol FrameSampler: AnyObject, Sendable {
    /// The shortest time between two frames it wants, in seconds.
    var interval: Double { get }
    /// `done` once the texture is no longer read: only then is the frame shown.
    func sample(_ texture: MTLTexture, gain: Float, time: Double, done: @escaping @Sendable () -> Void)
}

/// What mpv draws to on visionOS: a queue of textures RealityKit shows, handed out one
/// frame at a time (`FrameTarget`).
final class FrameTargetHost: FrameTarget, @unchecked Sendable {
    typealias Format = FrameTargetFormat

    private let lock = NSLock()
    // -- protected by lock
    private var drawables: TextureResource.DrawableQueue?
    private var format = Format(isExtendedRange: false, headroom: 1)
    private var width = 0, height = 0
    private var generation: UInt64 = 0
    private var drawable: TextureResource.Drawable?
    private var token: UInt64 = 0
    private var isRetryPending = false

    private var sampler: (any FrameSampler)?
    private var lastSample = 0.0
    private var gain: Float = 1
    private var pending: [TextureResource.Drawable] = []

    func setSampler(_ sampler: any FrameSampler) {
        lock.withLock {
            self.sampler = sampler
            lastSample = 0
        }
        retry?()
    }

    /// Nothing happens if another has taken its place.
    func removeSampler(_ sampler: (any FrameSampler)?) {
        lock.withLock {
            if let sampler, self.sampler === sampler { self.sampler = nil }
        }
    }

    /// What the material multiplies the textures by; the light goes by the same.
    func setGain(_ gain: Float) {
        lock.withLock { self.gain = gain }
    }

    func refreshLight() {
        lock.withLock { lastSample = 0 }
        retry?()
    }

    /// Asks mpv to try drawing again. Set by the player that draws here.
    var retry: (@Sendable () -> Void)? {
        get { lock.withLock { storedRetry } }
        set { lock.withLock { storedRetry = newValue } }
    }
    private var storedRetry: (@Sendable () -> Void)?

    /// Gives the target its textures, or other ones. mpv learns of it when it is told the
    /// target changed.
    func configure(drawables: TextureResource.DrawableQueue, width: Int, height: Int, format: Format) {
        drawables.allowsNextDrawableTimeout = true
        lock.withLock {
            self.drawables = drawables
            self.width = width
            self.height = height
            self.format = format
            generation += 1
        }
    }

    /// Takes the textures away: the target describes itself as not ready, and mpv plays on
    /// without drawing until it is configured again.
    func unconfigure() {
        lock.withLock {
            drawables = nil
            width = 0
            height = 0
            generation += 1
        }
    }

    func describe() -> FrameTargetDescription {
        lock.withLock { FrameTargetDescription(width: width, height: height, format: format, generation: generation) }
    }

    func acquire(generation: UInt64) -> FrameTargetAcquisition {
        let (queue, current) = lock.withLock { (drawables, self.generation) }
        guard let queue else { return .unavailable }
        guard generation == current else { return .reconfigure }
        // Outside the lock: this can wait. Nothing to draw to right now is not a failure:
        // the queue hands nothing out while nothing shows it.
        guard let next = try? queue.nextDrawable() else {
            retryLater()
            return .unavailable
        }
        let token: UInt64? = lock.withLock {
            guard self.generation == current else { return nil }
            drawable = next
            self.token += 1
            return self.token
        }
        // The queue was replaced meanwhile; its drawable goes with it.
        guard let token else { return .reconfigure }
        return .texture(next.texture, token: token)
    }

    /// A frame that found nothing to draw to is not drawn again by itself: while paused
    /// it would stay missing, as when the textures are new and nothing shows them yet. So
    /// mpv is asked again a moment later, once however often that happens meanwhile.
    private func retryLater() {
        let retry: (@Sendable () -> Void)? = lock.withLock {
            guard !isRetryPending else { return nil }
            isRetryPending = true
            return storedRetry
        }
        guard let retry else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.lock.withLock { self?.isRetryPending = false }
            retry()
        }
    }

    func complete(token: UInt64, isPresented: Bool) {
        let finished: TextureResource.Drawable? = lock.withLock {
            guard token == self.token, let drawable else { return nil }
            self.drawable = nil
            return drawable
        }
        // There is no way to give a drawable back but to present it, drawn or not.
        guard let finished else { return }
        let now = CACurrentMediaTime()
        var read: (any FrameSampler)?
        var gain: Float = 1
        let queued = lock.withLock {
            if pending.isEmpty {
                guard isPresented, let sampler, now - lastSample >= sampler.interval else { return false }
                read = sampler
                gain = self.gain
                lastSample = now
            }
            pending.append(finished)
            return true
        }
        if !queued { finished.present() }
        read?.sample(finished.texture, gain: gain, time: now) { [self] in presentPending() }
    }

    // A later frame must never overtake a frame the light is still sampling.
    private func presentPending() {
        while true {
            let next = lock.withLock { pending[0] }
            next.present()
            let empty = lock.withLock {
                pending.removeFirst()
                return pending.isEmpty
            }
            if empty { return }
        }
    }
}
