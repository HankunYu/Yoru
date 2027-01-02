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

    /// The light in an HDR file that is shown as the interface's white, in nits: the
    /// reference white of BT.2408. The ordinary things in a picture are about half as bright
    /// as in SDR, which leaves the highlights their room (the user's choice). iOS has 100,
    /// where the system fits the highlights to what the display has.
    static let whiteNits: Float = 203
    /// How far above white an HDR picture goes with nothing but the app's own dark around
    /// it. The headset was measured to show up to about twice white there; what is above
    /// that is cut off. The textures are made for this much.
    static let headroom: Float = 2
    /// The same with the real room in sight, as around a window: up to white and no
    /// further. The brighter the room, the less the display has left above white, down to
    /// nothing, and an app is not told how much.
    static let roomHeadroom: Float = 1
    /// The light that is 1 in a linear texture of mpv's.
    private static let unitNits: Float = 203

    /// What mpv is told while it draws this kind of picture into this kind of texture.
    static func settings(isHDR: Bool, isExtendedRange: Bool, headroom: Float) -> [(name: String, value: String)] {
        let isLinear = isHDR && isExtendedRange
        func nits(_ value: Float) -> String { isLinear ? String(Int(value.rounded())) : "auto" }
        return [
            // HDR gives its light in absolute terms, down to true black, which the textures
            // reach: left to suppose 1000:1, mpv lifts black to match. An SDR picture is
            // black where its values are zero, and is left alone.
            ("target-contrast", isHDR ? "inf" : "auto"),
            // Up to 203 nits mpv takes HLG for what it is on a display of 1000 nits, the
            // same light as in PQ. Above, it fits HLG to the peak given here, as HLG is
            // meant to be: darker as a whole, with nothing pressed.
            ("target-peak", nits(whiteNits * headroom)),
            // Subtitles at the white of the interface.
            ("sub-hdr-peak", nits(whiteNits)),
            ("image-subs-hdr-peak", isLinear ? nits(whiteNits) : "1000"),
        ]
    }

    /// What the values of such a texture are multiplied by for 1 to be the interface's white.
    static func gain(isExtendedRange: Bool) -> Float {
        isExtendedRange ? unitNits / whiteNits : 1
    }
}
