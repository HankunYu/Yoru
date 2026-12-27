import CoreGraphics
import Foundation

/// What was learned of a file's picture by looking into the file.
struct PictureEvidence: Sendable, Codable {
    var declaration = PictureDeclaration()
    /// The frame's size, 0 where the file did not say.
    var frameWidth = 0
    var frameHeight = 0
    var sample: FrameSample?

    init(declaration: PictureDeclaration = PictureDeclaration(), frameWidth: Int = 0, frameHeight: Int = 0, sample: FrameSample? = nil) {
        self.declaration = declaration
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.sample = sample
    }

    /// What a file's facts hold of its picture; nil where the file was never opened.
    init?(_ info: MediaInfo) {
        guard let width = info.width, let height = info.height else { return nil }
        self.init(declaration: info.declaration ?? PictureDeclaration(), frameWidth: width, frameHeight: height, sample: info.sample)
    }
}

/// Looks into a file before it is played, for how its frames are to be shown: what it
/// declares, and a frame to look at. The same short-lived mpv that makes thumbnails.
enum PresentationProbe {
    // Longer than this and playing goes on as the name had it; the menu is there.
    private static let patience: TimeInterval = 5

    /// What a file says and shows of its picture, or nil if nothing could be learned of
    /// it in time.
    ///
    /// - Parameter wantsFrame: Whether a frame is decoded to look at. Without one only
    ///   the file's head is read, which is all a file with a telling name needs.
    static func evidence(
        for playback: PlaybackLocation, wantsFrame: Bool, decodesLargePictures: Bool
    ) async -> PictureEvidence? {
        await Task.detached(priority: .userInitiated) {
            let deadline = Date().addingTimeInterval(patience)
            guard let (_, info) = ThumbnailRenderer.render(
                playback, framing: wantsFrame ? .whole : .none, decodesLargePictures: decodesLargePictures,
                isCancelled: { Date() > deadline }
            ) else { return nil }
            return PictureEvidence(
                declaration: info.declaration ?? PictureDeclaration(),
                frameWidth: info.width ?? 0, frameHeight: info.height ?? 0, sample: info.sample
            )
        }.value
    }
}

extension FrameSample {
    /// The whole of `image` drawn into the sample's square.
    init?(_ image: CGImage) {
        var luma = [UInt8](repeating: 0, count: Self.side * Self.side)
        let isDrawn = luma.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: Self.side, height: Self.side, bitsPerComponent: 8,
                bytesPerRow: Self.side, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            // Averages what falls into each value; picking single pixels would not do.
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
            return true
        }
        guard isDrawn else { return nil }
        self.init(luma: luma)
    }
}
