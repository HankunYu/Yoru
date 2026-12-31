import CoreGraphics
import Metal
import os
import RealityKit

/// The textures mpv draws into and the material that shows them, each eye its part.
/// Whatever puts the picture in front of the viewer, a screen in the window or a surface
/// around them, shows this one material; the textures are sized by the frame alone.
@MainActor @Observable
final class TextureOutput {
    typealias Frame = PictureFrame

    @ObservationIgnored let host = FrameTargetHost()
    /// Where the picture goes; nil while there is none.
    private(set) var geometry: PictureGeometry?
    /// Shows the picture on any mesh whose texture coordinates span it.
    private(set) var material: ShaderGraphMaterial?
    /// How the frames are packed; changing it rearranges the picture at once.
    var presentation = Presentation() {
        didSet { if presentation != oldValue { layOut() } }
    }
    /// The textures were replaced, which mpv has to be told.
    @ObservationIgnored var onTargetChange: (() -> Void)?
    /// Whether an HDR picture may go above white; mpv brings it down to white otherwise.
    /// Read as a player starts, like mpv's own rendering options.
    @ObservationIgnored var allowsHDR = true

    /// The light in an HDR file shown as white, in nits; see `DisplayP3Textures`.
    @ObservationIgnored var whiteNits = DisplayP3Textures.whiteNits {
        didSet {
            if whiteNits != oldValue { layOut() }
        }
    }
    /// The textures a drawable queue was measured to hold.
    private static let textureCount = 3

    @ObservationIgnored private var texture: TextureResource?
    @ObservationIgnored private var template: ShaderGraphMaterial?
    @ObservationIgnored private var frame: Frame?
    // The most pixels this file's textures may have, decided when its first frame is out.
    @ObservationIgnored private var pixelLimit: Int?
    /// For the diagnostics: the size the picture is drawn at.
    @ObservationIgnored private(set) var report: String?
    @ObservationIgnored private var target: Target?
    @ObservationIgnored private var queueBytes = 0

    private struct Target: Equatable {
        var width: Int
        var height: Int
        var format: FrameTargetHost.Format
    }

    /// Loads what every picture needs. Safe to call again.
    func prepare() async throws {
        guard template == nil || texture == nil else { return }
        var material = try await ShaderGraphMaterial(named: "/Root/Stereo", from: "Materials.usda", in: .main)
        // A dome is seen from inside.
        material.faceCulling = .none
        template = material
        texture = try await TextureResource(image: Self.placeholder(), options: .init(semantic: .color))
    }

    /// The frame is known, or changed.
    func frameChanged(_ frame: Frame) {
        guard frame != self.frame else { return }
        self.frame = frame
        layOut()
    }

    /// What mpv is told while it draws this frame.
    func settings(for frame: Frame) -> [(name: String, value: String)] {
        DisplayP3Textures.settings(isHDR: frame.isHDR, isExtendedRange: frame.isHDR && allowsHDR, whiteNits: whiteNits)
    }

    /// Another file is being loaded into the same player: its size is decided anew.
    func fileChanged() {
        frame = nil
        pixelLimit = nil
    }

    /// Gives the textures back once mpv is gone, and waits until the system has them.
    /// The next picture's textures on top of these can be more than the app is allowed.
    func release() async {
        host.unconfigure()
        geometry = nil
        material = nil
        frame = nil
        pixelLimit = nil
        target = nil
        let held = queueBytes
        queueBytes = 0
        guard held > 0, let texture else { return }
        // A texture lets go of its queue only when another queue takes its place, not
        // when an image does (measured), so a tiny one is put there.
        guard let small = try? TextureResource.DrawableQueue(.init(
            pixelFormat: .bgra8Unorm, width: 16, height: 16, usage: [.renderTarget, .shaderRead], mipmapsMode: .none
        )) else { return }
        let before = os_proc_available_memory()
        texture.replace(withDrawables: small)
        guard before > 0 else { return }
        let start = ContinuousClock.now
        while os_proc_available_memory() < before + held * 4 / 5, ContinuousClock.now - start < .seconds(4) {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func layOut() {
        guard let frame, let texture, var material = template else { return }
        let format = FrameTargetHost.Format(isExtendedRange: frame.isHDR && allowsHDR, headroom: DisplayP3Textures.headroom)
        if pixelLimit == nil {
            // The textures in use now are given back when the new ones take their place.
            let available = os_proc_available_memory()
            pixelLimit = PlaybackMemory.targetPixelLimit(
                available: available > 0 ? Int64(available + queueBytes) : 0,
                frameWidth: frame.decodedWidth, frameHeight: frame.decodedHeight, bytesPerPixel: format.bytesPerPixel,
                textureCount: Self.textureCount
            )
        }
        let geometry = PictureGeometry(
            frameWidth: frame.width, frameHeight: frame.height, presentation: presentation, maxPixels: pixelLimit ?? .max
        )
        let wanted = Target(width: geometry.targetWidth, height: geometry.targetHeight, format: format)
        do {
            if wanted != target {
                let queue = try TextureResource.DrawableQueue(.init(
                    pixelFormat: format.pixelFormat, width: wanted.width, height: wanted.height,
                    usage: [.renderTarget, .shaderRead], mipmapsMode: .none
                ))
                texture.replace(withDrawables: queue)
                host.configure(drawables: queue, width: wanted.width, height: wanted.height, format: format)
                queueBytes = wanted.width * wanted.height * format.bytesPerPixel * Self.textureCount
                target = wanted
                report = PictureGeometry.report(
                    targetWidth: wanted.width, targetHeight: wanted.height, of: frame, isFloat: format.isExtendedRange
                )
                onTargetChange?()
                Log.player.info("Frame target \(wanted.width)×\(wanted.height), \(format.isExtendedRange ? "float" : "8 bit", privacy: .public), frame \(frame.width)×\(frame.height)")
            }
            let gain = DisplayP3Textures.gain(isExtendedRange: format.isExtendedRange, whiteNits: whiteNits)
            host.setGain(gain)
            try material.setParameter(name: "Gain", value: .float(gain))
            try material.setParameter(name: "Frame", value: .textureResource(texture))
            try material.setParameter(name: "LeftScale", value: .simd2Float(geometry.scale))
            try material.setParameter(name: "RightScale", value: .simd2Float(geometry.scale))
            try material.setParameter(name: "LeftOffset", value: .simd2Float(geometry.leftOffset))
            try material.setParameter(name: "RightOffset", value: .simd2Float(geometry.rightOffset))
            self.material = material
            self.geometry = geometry
        } catch {
            Log.player.error("Making the frame target failed: \(error, privacy: .public)")
        }
    }

    private static func placeholder() throws -> CGImage {
        let context = CGContext(
            data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let image = context?.makeImage() else { throw CocoaError(.featureUnsupported) }
        return image
    }
}
