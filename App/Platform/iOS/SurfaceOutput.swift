import Metal
import os
import UIKit

/// The view a surrounding picture is drawn in. It takes no touches: they belong to the
/// player's view under it.
final class SurfaceView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
    /// Called after a layout pass has applied the new drawable size.
    var onLayout: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isUserInteractionEnabled = false
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: SurfaceView, _) in
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Physical pixels per point, as the player's own view has them.
        let scale = window?.windowScene?.screen.nativeScale ?? traitCollection.displayScale
        metalLayer.contentsScale = scale
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        if size.width > 1, size.height > 1, metalLayer.drawableSize != size {
            metalLayer.drawableSize = size
        }
        onLayout?()
    }
}

/// A picture made to surround the viewer, on iOS: the textures mpv draws into, sized by
/// the frame, and the view that shows one eye of them on the projection's surface. What
/// `TextureOutput` is on visionOS, with a camera in place of the headset.
///
/// mpv renders into the textures with `gpu-context=moltenvk-texture`. A player draws
/// either here or straight to its layer, from its start to its end: one that runs cannot
/// go from one to the other.
@MainActor
final class SurfaceOutput {
    let view = SurfaceView()
    let textures: FrameTextures
    let renderer: SurfaceRenderer

    /// How the frames are packed and what surface they belong on.
    var presentation = Presentation() {
        didSet { if presentation != oldValue { layOut() } }
    }
    /// The textures are of another kind than before: mpv is to be told the primaries
    /// to render to, as its `target-prim`.
    var onPrimariesChange: ((String) -> Void)?
    /// The textures could not be made.
    var onFailure: (() -> Void)?

    private var frame: PictureFrame?
    // The most pixels this file's textures may have, decided when its first frame is out.
    private var pixelLimit: Int?
    private var format: FrameTargetFormat?

    /// As far above white as mpv is given to render to: more than any phone shows, and
    /// what the float textures were measured with.
    private static let greatestHeadroom: CGFloat = 8

    init?() {
        guard let renderer = SurfaceRenderer(layer: view.metalLayer) else { return nil }
        self.renderer = renderer
        textures = FrameTextures(device: renderer.device)
        renderer.textures = textures
        view.onLayout = { [weak renderer] in renderer?.layerResized() }
        textures.onFailure = { [weak self] in
            Task { @MainActor in self?.onFailure?() }
        }
    }

    /// The frame is known, or changed.
    func frameChanged(_ frame: PictureFrame) {
        guard frame != self.frame else { return }
        self.frame = frame
        layOut()
    }

    /// Another file is being loaded into the same player: its size is decided anew.
    func fileChanged() {
        frame = nil
        pixelLimit = nil
    }

    /// Gives the textures back. The player that drew into them is to be gone.
    func release() {
        renderer.isRunning = false
        textures.unconfigure()
        frame = nil
        pixelLimit = nil
        format = nil
    }

    private func layOut() {
        guard let frame else { return }
        // HDR only where the screen shows it; elsewhere mpv brings the picture down to
        // white itself. An SDR picture stays in 8 bits: in float textures mpv was
        // measured to lift its black.
        let headroom = min(view.window?.windowScene?.screen.potentialEDRHeadroom ?? 1, Self.greatestHeadroom)
        let isExtended = frame.isHDR && headroom > 1
        let format = FrameTargetFormat(isExtendedRange: isExtended, headroom: isExtended ? Float(headroom) : 1)
        if pixelLimit == nil {
            // The textures in use now are given back before the new ones are made.
            let available = os_proc_available_memory()
            pixelLimit = PlaybackMemory.targetPixelLimit(
                available: available > 0 ? Int64(available + textures.byteCount) : 0,
                frameWidth: frame.decodedWidth, frameHeight: frame.decodedHeight,
                bytesPerPixel: format.bytesPerPixel, textureCount: FrameTextures.count
            )
        }
        let geometry = PictureGeometry(
            frameWidth: frame.width, frameHeight: frame.height, presentation: presentation, maxPixels: pixelLimit ?? .max
        )
        textures.configure(width: geometry.targetWidth, height: geometry.targetHeight, format: format)
        renderer.screenHeadroom = headroom
        renderer.show(presentation, geometry: geometry)
        if format != self.format {
            self.format = format
            // The frame target has no word for primaries, and mpv takes BT.709 for it.
            // Float textures go to a layer in Display P3, which mpv is told from outside.
            onPrimariesChange?(isExtended ? "display-p3" : "auto")
            Log.player.info("Surface textures \(geometry.targetWidth)×\(geometry.targetHeight), \(isExtended ? "float" : "8 bit", privacy: .public), frame \(frame.width)×\(frame.height)")
        }
    }
}
