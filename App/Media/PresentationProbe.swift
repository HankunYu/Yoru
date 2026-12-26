import CoreGraphics
import Foundation

/// Looks into a file before it is played, for how its frames are to be shown: what it
/// declares, and a frame to look at. The same short-lived mpv that makes thumbnails.
enum PresentationProbe {
    // Longer than this and playing starts as an ordinary picture; the menu is there.
    private static let patience: TimeInterval = 5

    /// The guess for a file, or nil if nothing could be learned of it in time.
    static func suggestion(for playback: PlaybackLocation, decodesLargePictures: Bool) async -> Presentation? {
        await Task.detached(priority: .userInitiated) {
            let deadline = Date().addingTimeInterval(patience)
            guard let (image, info) = ThumbnailRenderer.render(
                playback, framing: .whole, decodesLargePictures: decodesLargePictures,
                isCancelled: { Date() > deadline }
            ), let width = info.width, let height = info.height else { return nil }
            return Presentation.suggested(
                frameWidth: width, frameHeight: height, stereoMode: info.stereoMode,
                sample: image.flatMap(FrameSample.init)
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
