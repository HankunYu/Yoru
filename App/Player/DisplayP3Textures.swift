/// What mpv is told to write a picture in Display P3 into textures of the app's own, HDR
/// or not, so that it is shown as it is meant. Measured, see "HDR in the headset" in
/// Docs/VisionOS.md.
enum DisplayP3Textures {
    /// What mpv is started with.
    static let options: [(name: String, value: String)] = [
        // RealityKit takes a texture's values for Display P3, and says nothing of it. The
        // frame target has no word for primaries; with the hint on, mpv would not go by
        // the ones named here.
        ("target-colorspace-hint", "no"),
        ("target-prim", "display-p3"),
        // Leaves everything up to about white as bright as the file has it and makes the
        // room for the highlights above that. mpv's own choice took up to a stop from the
        // ordinary things in the picture. By what the file says of its peak and not by
        // each scene's, so that the same light looks the same from scene to scene.
        ("tone-mapping", "bt.2390"),
        ("hdr-compute-peak", "no"),
    ]

    /// The light in an HDR file that is shown as the interface's white, in nits. SDR is made
    /// with its white at 100, so the ordinary things in a picture are as bright in HDR as
    /// they are in SDR, and HDR adds what is brighter. The same as on iOS.
    static let whiteNits = Float(MetalLayer.whiteNits)
    /// How far above white an HDR picture goes. The headset was measured to show up to
    /// about twice white; what is above that is cut off.
    static let headroom: Float = 2
    /// The light that is 1 in a linear texture of mpv's.
    private static let unitNits: Float = 203

    /// What mpv is told while it draws this kind of picture into this kind of texture.
    static func settings(isHDR: Bool, isExtendedRange: Bool, whiteNits: Float = whiteNits) -> [(name: String, value: String)] {
        let isAboveWhite = isHDR && isExtendedRange
        func nits(_ value: Float) -> String { isAboveWhite ? String(Int(value.rounded())) : "auto" }
        return [
            // HDR gives its light in absolute terms, down to true black, which the textures
            // reach: left to suppose 1000:1, mpv lifts black to match. An SDR picture is
            // black where its values are zero, and is left alone.
            ("target-contrast", isHDR ? "inf" : "auto"),
            // Below 203 nits mpv also takes HLG for what it is on a display of 1000 nits,
            // the same light as in PQ. Above, it would fit HLG to the peak given here and
            // show it half as bright.
            ("target-peak", nits(whiteNits * headroom)),
            // Subtitles at the white of the interface.
            ("sub-hdr-peak", nits(whiteNits)),
            ("image-subs-hdr-peak", isAboveWhite ? nits(whiteNits) : "1000"),
        ]
    }

    /// What the values of such a texture are multiplied by for 1 to be the interface's white.
    static func gain(isExtendedRange: Bool, whiteNits: Float = whiteNits) -> Float {
        isExtendedRange ? unitNits / whiteNits : 1
    }
}
