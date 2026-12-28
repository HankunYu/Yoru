import simd

/// A video's frame, as far as drawing it into textures of the app's own goes.
struct PictureFrame: Equatable, Sendable {
    /// As displayed: cropped, with the pixel aspect applied, turned.
    var width: Int
    var height: Int
    /// As decoded, which is what takes the memory.
    var decodedWidth: Int
    var decodedHeight: Int
    var isHDR: Bool

    /// From mpv's `video-out-params`: what reaches the video output, after the filters.
    init?(videoOutParams value: MPVValue) {
        guard let width = value["dw"]?.intValue, let height = value["dh"]?.intValue, width > 0, height > 0 else {
            return nil
        }
        let isTurned = (value["rotate"]?.intValue ?? 0) % 180 != 0
        let gamma = value["gamma"]?.stringValue
        self.width = isTurned ? height : width
        self.height = isTurned ? width : height
        decodedWidth = value["w"]?.intValue ?? width
        decodedHeight = value["h"]?.intValue ?? height
        isHDR = gamma == "pq" || gamma == "hlg"
    }
}

/// Where a picture goes, worked out once from what the frame is and how it is packed.
/// The size of the textures mpv draws into, the part of them each eye samples and the
/// shape of a flat screen all come from here; nothing else decides a proportion.
struct PictureGeometry: Equatable, Sendable {
    /// Size of the texture the whole frame is drawn into.
    var targetWidth: Int
    var targetHeight: Int
    /// Width over height of one eye's picture as it is to be seen.
    var eyeAspect: Float
    /// Scale and offsets on the texture coordinate that pick one eye's part. Texture
    /// coordinates run from the bottom left.
    var scale: SIMD2<Float>
    var leftOffset: SIMD2<Float>
    var rightOffset: SIMD2<Float>

    /// - Parameters:
    ///   - frameWidth, frameHeight: The whole frame as displayed: after cropping, pixel
    ///     aspect and rotation (mpv's `video-out-params` `dw` and `dh`, swapped for a
    ///     quarter turn).
    ///   - maxPixels: The most pixels the target may have; a larger frame is scaled down
    ///     in proportion.
    init(frameWidth: Int, frameHeight: Int, presentation: Presentation, maxPixels: Int = .max) {
        let pixels = Double(frameWidth) * Double(frameHeight)
        let fit = min(1, (Double(maxPixels) / pixels).squareRoot())
        // Even, so a pair splits on a whole pixel.
        targetWidth = max(2, Int((Double(frameWidth) * fit / 2).rounded(.down)) * 2)
        targetHeight = max(2, Int((Double(frameHeight) * fit / 2).rounded(.down)) * 2)

        let frameAspect = Float(frameWidth) / Float(frameHeight)
        let unpacked: Float = presentation.packing == .half ? 2 : 1
        switch presentation.layout {
        case .mono: eyeAspect = frameAspect
        case .sideBySide: eyeAspect = frameAspect / 2 * unpacked
        case .overUnder: eyeAspect = frameAspect * 2 / unpacked
        }

        scale = [1, 1]
        var second = SIMD2<Float>(0, 0)
        switch presentation.layout {
        case .mono: break
        case .sideBySide: scale.x = 0.5; second.x = 0.5
        case .overUnder: scale.y = 0.5; second.y = 0.5
        }
        // The left eye is the left half, or the top half, which is the upper half of v.
        var left = SIMD2<Float>(0, 0), right = second
        if presentation.layout == .overUnder { left = second; right = .zero }
        if presentation.swapsEyes { swap(&left, &right) }
        // Keep each eye half a texel inside its part along the split, or filtering at
        // the seam reads the other eye's edge.
        var inset = SIMD2<Float>(0, 0)
        if presentation.layout == .sideBySide { inset.x = 0.5 / Float(targetWidth) }
        if presentation.layout == .overUnder { inset.y = 0.5 / Float(targetHeight) }
        scale -= inset * 2
        leftOffset = left + inset
        rightOffset = right + inset
    }

    /// For the diagnostics: the size mpv draws at, and how much of the frame's own size
    /// that is where it had to be made smaller to fit the memory.
    static func report(targetWidth: Int, targetHeight: Int, of frame: PictureFrame, isFloat: Bool) -> String {
        let depth = isFloat ? "float" : "8 bit"
        guard targetWidth < frame.width || targetHeight < frame.height else {
            return "drawn at \(targetWidth)×\(targetHeight), \(depth), full size"
        }
        let share = Int((Double(targetWidth) / Double(frame.width) * 100).rounded())
        return "drawn at \(targetWidth)×\(targetHeight), \(depth), REDUCED to \(share)% of \(frame.width)×\(frame.height)"
    }

    /// A flat screen of this picture's shape that fits in the given box.
    func screenSize(maxWidth: Float, maxHeight: Float) -> SIMD2<Float> {
        eyeAspect >= maxWidth / maxHeight
            ? [maxWidth, maxWidth / eyeAspect]
            : [maxHeight * eyeAspect, maxHeight]
    }
}
