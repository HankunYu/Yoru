import Foundation
import Libmpv
import Metal

/// What the textures mpv draws into are, and how the picture is to be written into them.
struct FrameTargetFormat: Equatable, Sendable {
    /// Linear values in 16-bit float, with room above white; or sRGB in 8 bits.
    var isExtendedRange: Bool
    /// How far above white the display goes, for an extended range target.
    var headroom: Float

    var pixelFormat: MTLPixelFormat { isExtendedRange ? .rgba16Float : .bgra8Unorm_srgb }
    var bytesPerPixel: Int { isExtendedRange ? 8 : 4 }
}

/// A target as it stands. A width or height of 0 says it is not ready: mpv plays on and
/// draws nothing.
struct FrameTargetDescription: Sendable {
    var width: Int
    var height: Int
    var format: FrameTargetFormat
    /// Changes whenever anything else here does.
    var generation: UInt64
}

/// What a target answers when mpv asks for the texture of the next frame.
enum FrameTargetAcquisition {
    /// Not retained for mpv: valid until `complete` is called with the token.
    case texture(MTLTexture, token: UInt64)
    /// Nothing to draw to right now; the frame is skipped.
    case unavailable
    /// The description changed: mpv reads it again before the next frame.
    case reconfigure
}

/// Textures of the app's own that mpv draws into, handed out one frame at a time through
/// the fork's frame target interface (`mpv/frame_target.h`, `gpu-context=moltenvk-texture`).
///
/// mpv calls in from its video output thread and keeps the target alive until it has let
/// go of it, which can be after the player was told to stop. Nothing here may wait for
/// the main thread or call into mpv.
protocol FrameTarget: AnyObject, Sendable {
    /// Asks mpv to try drawing again. Set by the player that draws here.
    var retry: (@Sendable () -> Void)? { get set }

    func describe() -> FrameTargetDescription
    /// At most one texture is out at a time. May wait, but not longer than a frame.
    func acquire(generation: UInt64) -> FrameTargetAcquisition
    /// Called once for every texture handed out, when the GPU has finished with it.
    func complete(token: UInt64, isPresented: Bool)
}

extension FrameTarget {
    /// The struct for `mpv_set_frame_target`, holding a reference mpv gives back through
    /// `release`.
    func makeMPVTarget() -> mpv_frame_target {
        mpv_frame_target(
            ctx: Unmanaged.passRetained(FrameTargetBox(self)).toOpaque(),
            describe: { context, result in
                guard let result else { return }
                let description = FrameTargetBox.target(context).describe()
                let format = description.format
                result.pointee.width = Int32(description.width)
                result.pointee.height = Int32(description.height)
                result.pointee.generation = description.generation
                result.pointee.format = format.isExtendedRange ? MPV_FRAME_TARGET_FORMAT_RGBA16F : MPV_FRAME_TARGET_FORMAT_BGRA8
                // A float texture is sampled as it is, so it takes linear values; an sRGB
                // one takes encoded values and decodes them when sampled.
                result.pointee.transfer = format.isExtendedRange ? MPV_FRAME_TARGET_TRANSFER_LINEAR : MPV_FRAME_TARGET_TRANSFER_SRGB
                result.pointee.headroom = format.isExtendedRange ? format.headroom : 1
            },
            acquire: { context, generation, texture, token in
                switch FrameTargetBox.target(context).acquire(generation: generation) {
                case .texture(let handed, let number):
                    texture?.pointee = Unmanaged.passUnretained(handed as AnyObject).toOpaque()
                    token?.pointee = number
                    return MPV_FRAME_TARGET_OK
                case .unavailable:
                    return MPV_FRAME_TARGET_UNAVAILABLE
                case .reconfigure:
                    return MPV_FRAME_TARGET_RECONFIGURE
                }
            },
            complete: { context, token, presented in
                FrameTargetBox.target(context).complete(token: token, isPresented: presented != 0)
            },
            release: { context in
                guard let context else { return }
                Unmanaged<FrameTargetBox>.fromOpaque(context).release()
            }
        )
    }
}

/// Carries a target through mpv's `void *`.
private final class FrameTargetBox {
    let target: any FrameTarget

    init(_ target: any FrameTarget) {
        self.target = target
    }

    static func target(_ context: UnsafeMutableRawPointer?) -> any FrameTarget {
        Unmanaged<FrameTargetBox>.fromOpaque(context!).takeUnretainedValue().target
    }
}
