import Foundation
import Libmpv
import Metal
import RealityKit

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
    private var presented = 0
    private var isRetryPending = false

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

    /// Frames drawn since the last call.
    func takePresentedCount() -> Int {
        lock.withLock {
            defer { presented = 0 }
            return presented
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
            if isPresented { presented += 1 }
            return drawable
        }
        // There is no way to give a drawable back but to present it, drawn or not.
        finished?.present()
    }
}
