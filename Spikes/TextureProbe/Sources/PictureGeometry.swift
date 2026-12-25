import simd

enum Packing: String, CaseIterable, Identifiable {
    case full = "Full", half = "Half"
    var id: Self { self }
}

/// Where the picture goes, worked out once from what the frame is and how it is packed.
/// The target's size, the part of the texture each eye samples and the shape of a flat
/// screen all come from here; nothing else decides a proportion.
struct PictureGeometry: Equatable {
    /// Size of the texture mpv or a pattern draws the whole frame into.
    var targetWidth: Int
    var targetHeight: Int
    /// Width over height of one eye's picture as it is to be seen.
    var eyeAspect: Float
    /// Scale and offsets on the texture coordinate that pick one eye's part.
    var scale: SIMD2<Float>
    var leftOffset: SIMD2<Float>
    var rightOffset: SIMD2<Float>

    /// - Parameters:
    ///   - frameWidth, frameHeight: the whole frame as displayed: after cropping, pixel
    ///     aspect and rotation (mpv's `video-out-params` `dw` and `dh`, swapped for a
    ///     quarter turn).
    ///   - packing: a half pair holds each eye at half its width (side by side) or half
    ///     its height (over-under). Two files of the same size and layout can differ in
    ///     this alone, so the size cannot tell.
    ///   - maxEdge: the longest side the target may have; larger frames are scaled down.
    init(
        frameWidth: Int, frameHeight: Int, layout: StereoLayout, packing: Packing,
        swapsEyes: Bool, flipsVertically: Bool, maxEdge: Int
    ) {
        let fit = min(1, Double(maxEdge) / Double(max(frameWidth, frameHeight)))
        // Even, so a pair splits on a whole pixel.
        targetWidth = max(2, Int((Double(frameWidth) * fit / 2).rounded()) * 2)
        targetHeight = max(2, Int((Double(frameHeight) * fit / 2).rounded()) * 2)

        let frameAspect = Float(frameWidth) / Float(frameHeight)
        switch layout {
        case .mono: eyeAspect = frameAspect
        case .sideBySide: eyeAspect = frameAspect / 2 * (packing == .half ? 2 : 1)
        case .overUnder: eyeAspect = frameAspect * 2 / (packing == .half ? 2 : 1)
        }

        scale = [1, 1]
        var second = SIMD2<Float>(0, 0)
        switch layout {
        case .mono: break
        case .sideBySide: scale.x = 0.5; second.x = 0.5
        case .overUnder: scale.y = 0.5; second.y = 0.5
        }
        // In an over-under frame the left eye is the top half, which is the upper half
        // of v only if v grows upward; the flip toggle settles which it is.
        var left = SIMD2<Float>(0, 0), right = second
        if layout == .overUnder, !flipsVertically { left = second; right = .zero }
        if swapsEyes { swap(&left, &right) }
        if flipsVertically {
            scale.y = -scale.y
            left.y = 1 - left.y
            right.y = 1 - right.y
        }
        // Keep each eye half a texel inside its part along the split, or filtering at
        // the seam reads the other eye's edge.
        let texel = SIMD2<Float>(1 / Float(targetWidth), 1 / Float(targetHeight))
        var inset = SIMD2<Float>(0, 0)
        if layout == .sideBySide { inset.x = texel.x / 2 }
        if layout == .overUnder { inset.y = texel.y / 2 }
        let direction = SIMD2<Float>(scale.x < 0 ? -1 : 1, scale.y < 0 ? -1 : 1)
        scale -= direction * inset * 2
        leftOffset = left + direction * inset
        rightOffset = right + direction * inset
    }

    /// A flat screen of this picture's shape that fits in the given box.
    func screenSize(maxWidth: Float, maxHeight: Float) -> (width: Float, height: Float) {
        eyeAspect >= maxWidth / maxHeight
            ? (maxWidth, maxWidth / eyeAspect)
            : (maxHeight * eyeAspect, maxHeight)
    }
}
