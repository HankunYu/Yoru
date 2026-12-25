import Foundation
import Libmpv
import Metal
import RealityKit

/// What mpv draws to on visionOS: a queue of textures RealityKit shows, handed out one
/// frame at a time through the fork's frame target interface (`mpv/frame_target.h`).
///
/// mpv calls in from its video output thread and keeps the host alive until it has let go
/// of it, which can be after the player was told to stop. Nothing here waits for the main
/// thread.
final class FrameTargetHost: @unchecked Sendable {
    /// What the textures are and how the picture is to be written into them.
    struct Format: Equatable, Sendable {
        /// Linear values in 16-bit float, with room above white; or sRGB in 8 bits.
        var isExtendedRange: Bool
        /// How far above white the display goes, for an extended range target.
        var headroom: Float

        var pixelFormat: MTLPixelFormat { isExtendedRange ? .rgba16Float : .bgra8Unorm_srgb }
        var bytesPerPixel: Int { isExtendedRange ? 8 : 4 }
    }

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

    /// The struct for `mpv_set_frame_target`, holding a reference mpv gives back through
    /// `release`.
    func makeTarget() -> mpv_frame_target {
        mpv_frame_target(
            ctx: Unmanaged.passRetained(self).toOpaque(),
            describe: { context, description in
                Unmanaged<FrameTargetHost>.fromOpaque(context!).takeUnretainedValue().describe(&description!.pointee)
            },
            acquire: { context, generation, texture, token in
                Unmanaged<FrameTargetHost>.fromOpaque(context!).takeUnretainedValue()
                    .acquire(generation: generation, texture: texture!, token: token!)
            },
            complete: { context, token, presented in
                Unmanaged<FrameTargetHost>.fromOpaque(context!).takeUnretainedValue()
                    .complete(token: token, isPresented: presented != 0)
            },
            release: { context in
                Unmanaged<FrameTargetHost>.fromOpaque(context!).release()
            }
        )
    }

    private func describe(_ result: inout mpv_frame_target_desc) {
        let format = lock.withLock {
            result.width = Int32(width)
            result.height = Int32(height)
            result.generation = generation
            return self.format
        }
        result.format = format.isExtendedRange ? MPV_FRAME_TARGET_FORMAT_RGBA16F : MPV_FRAME_TARGET_FORMAT_BGRA8
        // A float texture is sampled as it is, so it takes linear values; an sRGB one
        // takes encoded values and decodes them when sampled.
        result.transfer = format.isExtendedRange ? MPV_FRAME_TARGET_TRANSFER_LINEAR : MPV_FRAME_TARGET_TRANSFER_SRGB
        result.headroom = format.isExtendedRange ? format.headroom : 1
    }

    private func acquire(
        generation: UInt64, texture: UnsafeMutablePointer<UnsafeMutableRawPointer?>, token: UnsafeMutablePointer<UInt64>
    ) -> mpv_frame_target_status {
        let (queue, current) = lock.withLock { (drawables, self.generation) }
        guard let queue else { return MPV_FRAME_TARGET_UNAVAILABLE }
        guard generation == current else { return MPV_FRAME_TARGET_RECONFIGURE }
        // Outside the lock: this can wait. Nothing to draw to right now is not a failure:
        // the queue hands nothing out while nothing shows it.
        guard let next = try? queue.nextDrawable() else {
            retryLater()
            return MPV_FRAME_TARGET_UNAVAILABLE
        }
        let isCurrent = lock.withLock {
            guard self.generation == current else { return false }
            drawable = next
            self.token += 1
            token.pointee = self.token
            return true
        }
        // The queue was replaced meanwhile; its drawable goes with it.
        guard isCurrent else { return MPV_FRAME_TARGET_RECONFIGURE }
        texture.pointee = Unmanaged.passUnretained(next.texture as AnyObject).toOpaque()
        return MPV_FRAME_TARGET_OK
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

    private func complete(token: UInt64, isPresented: Bool) {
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
