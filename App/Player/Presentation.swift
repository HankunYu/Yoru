import Foundation

/// How the two eyes' pictures are packed into one frame.
enum StereoLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case mono, sideBySide, overUnder
    var id: Self { self }
}

/// Whether a packed frame holds each eye whole, or squeezed to half along the split.
enum Packing: String, Codable, CaseIterable, Identifiable, Sendable {
    case full, half
    var id: Self { self }
}

/// A part of the whole equirectangular picture: how much of it is missing at each edge,
/// each from 0 to 1 of the whole. The whole is all around and from pole to pole, with
/// straight ahead in its middle.
struct SphereRegion: Codable, Equatable, Sendable {
    var left = 0.0
    var top = 0.0
    var right = 0.0
    var bottom = 0.0

    static let full = SphereRegion()
    /// The half in front of the viewer.
    static let frontHalf = SphereRegion(left: 0.25, right: 0.25)

    /// Whether any picture is left.
    var isValid: Bool {
        [left, top, right, bottom].allSatisfy { $0.isFinite && $0 >= 0 } && left + right < 1 && top + bottom < 1
    }

    /// How far around the viewer it reaches, in degrees.
    var longitudeSpan: Double { (1 - left - right) * 360 }
    /// Where its middle lies, in degrees to the right of straight ahead.
    var longitudeCenter: Double { (left - right) * 180 }
}

/// How the six faces of a cube are laid into a frame, three across and two down.
enum CubeFaces: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Right, left, up over down, front, back, the top face's upper edge to the front:
    /// layout 0 of Google's spherical video metadata.
    case standard
    /// The same order with the top and bottom faces turned half around, as FFmpeg's
    /// `c3x2` writes them.
    case turned
    /// Left, front, right over down, back, up, the lower row lying on its side, each
    /// face spaced by angle and not by length: the equi-angular cubemap of YouTube.
    case equiAngular
    var id: Self { self }
}

/// What surface the picture belongs on.
enum Projection: Equatable, Sendable {
    /// A flat screen.
    case flat
    /// Equirectangular: longitude across, latitude down, the given part of the sphere.
    case equirectangular(SphereRegion)
    /// One circle seen through a fisheye lens looking straight ahead, the angle from
    /// its axis growing evenly with the distance from the circle's middle.
    /// `fieldOfView` is the whole angle the circle spans, in degrees.
    case fisheye(fieldOfView: Double)
    /// The six faces of a cube around the viewer. `inset` is the part of a face's
    /// width left unused at each of its edges.
    case cubemap(CubeFaces, inset: Double)

    static let equirectangular180 = Projection.equirectangular(.frontHalf)
    static let equirectangular360 = Projection.equirectangular(.full)

    /// The fields of view a fisheye is offered at.
    static let fisheyeFields: [Double] = [180, 190, 200, 220]
    static let fisheyeRange = 60.0...280.0

    /// How far around the viewer the picture reaches and where its middle lies, in
    /// degrees; nil for a flat one.
    var horizontalSpan: (span: Double, center: Double)? {
        switch self {
        case .flat: nil
        case .equirectangular(let region): (region.longitudeSpan, region.longitudeCenter)
        case .fisheye(let fieldOfView): (min(fieldOfView, 360), 0)
        case .cubemap: (360, 0)
        }
    }

    /// Whether the picture is around the viewer and leaves a part of what is there open, so
    /// that it matters what that is.
    var isPartlyOpen: Bool { horizontalSpan.map { $0.span < 350 } ?? false }
}

/// The kinds of projection there are to choose from, without what each is set to.
enum ProjectionKind: String, CaseIterable, Identifiable, Sendable {
    case flat, equirectangular180, equirectangular360, fisheye, cubemap, equiAngularCubemap
    var id: Self { self }
}

extension Projection {
    var kind: ProjectionKind? {
        switch self {
        case .flat: .flat
        case .equirectangular(.frontHalf): .equirectangular180
        case .equirectangular(.full): .equirectangular360
        // A part that is neither: what a file declared, and not one of the choices.
        case .equirectangular: nil
        case .fisheye: .fisheye
        case .cubemap(.equiAngular, _): .equiAngularCubemap
        case .cubemap: .cubemap
        }
    }

    /// The projection of a kind, set as a file of that kind most often is.
    init(_ kind: ProjectionKind) {
        self = switch kind {
        case .flat: .flat
        case .equirectangular180: .equirectangular180
        case .equirectangular360: .equirectangular360
        case .fisheye: .fisheye(fieldOfView: 180)
        case .cubemap: .cubemap(.standard, inset: 0)
        case .equiAngularCubemap: .cubemap(.equiAngular, inset: 0)
        }
    }
}

/// Stored as one word, so that what an earlier version wrote still reads and a later
/// one's is only not understood: `flat`, `dome180`, `sphere360`,
/// `equirectangular:left,top,right,bottom`, `fisheye:190`, `cubemap:standard:0.01`.
extension Projection: Codable {
    init(from decoder: Decoder) throws {
        let word = try decoder.singleValueContainer().decode(String.self)
        guard let projection = Projection(word: word) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unknown projection \(word)"))
        }
        self = projection
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(word)
    }

    init?(word: String) {
        let parts = word.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        switch (parts[0], parts.count) {
        case ("flat", 1): self = .flat
        case ("dome180", 1): self = .equirectangular180
        case ("sphere360", 1): self = .equirectangular360
        case ("equirectangular", 2):
            let edges = parts[1].split(separator: ",").compactMap { Double($0) }
            guard edges.count == 4 else { return nil }
            let region = SphereRegion(left: edges[0], top: edges[1], right: edges[2], bottom: edges[3])
            guard region.isValid else { return nil }
            self = .equirectangular(region)
        case ("fisheye", 2):
            guard let fieldOfView = Double(parts[1]), Self.fisheyeRange.contains(fieldOfView) else { return nil }
            self = .fisheye(fieldOfView: fieldOfView)
        case ("cubemap", 3):
            guard let faces = CubeFaces(rawValue: parts[1]), let inset = Double(parts[2]), (0..<0.5).contains(inset) else {
                return nil
            }
            self = .cubemap(faces, inset: inset)
        default: return nil
        }
    }

    var word: String {
        switch self {
        case .flat: "flat"
        case .equirectangular(.frontHalf): "dome180"
        case .equirectangular(.full): "sphere360"
        case .equirectangular(let region): "equirectangular:\(region.left),\(region.top),\(region.right),\(region.bottom)"
        case .fisheye(let fieldOfView): "fisheye:\(fieldOfView)"
        case .cubemap(let faces, let inset): "cubemap:\(faces.rawValue):\(inset)"
        }
    }
}

/// A turn of the whole sphere about the viewer, in degrees, as a file declares it:
/// yaw brings what is ahead to the right, pitch brings it up, roll tips it to the right.
struct SpherePose: Codable, Equatable, Sendable {
    var yaw = 0.0
    var pitch = 0.0
    var roll = 0.0
}

/// What a file's frames are, as far as showing them goes. Little of it can be read off
/// the frame's size: two files of the same size and layout can differ in packing alone.
/// So it is the user's choice, remembered for the file. Until they choose it is a guess:
/// from what the file declares of itself, then the tags in its name, then how a frame
/// of it looks. Its parts (`PresentationPart`) are guessed and chosen each by itself.
///
/// Where the picture is shown, in a window or around the viewer, is not part of this.
struct Presentation: Codable, Equatable, Sendable {
    var projection = Projection.flat
    var layout = StereoLayout.mono
    var packing = Packing.full
    var swapsEyes = false
    /// Nil for a sphere that stands as it is.
    var pose: SpherePose?

    /// Whether the picture has to surround the viewer to be seen as meant.
    var isImmersive: Bool { projection != .flat }

    /// What mpv is to be told the frames are, so that it draws subtitles and its OSD once
    /// for each eye: a `stereo-in` value of the `format` filter. Nil for one picture.
    var stereoTag: String? {
        switch layout {
        case .mono: nil
        case .sideBySide: swapsEyes ? "sbs2r" : "sbs2l"
        case .overUnder: swapsEyes ? "ab2r" : "ab2l"
        }
    }
}

/// The parts of a presentation that are found out, and chosen, apart from each other.
enum PresentationPart: String, Codable, CaseIterable, Sendable {
    /// The surface, what it is set to and how it is turned.
    case projection
    /// How the eyes are packed: the layout, the packing and which eye comes first.
    case layout
}

/// What a part of a presentation rests on.
enum PresentationSource: Equatable, Sendable {
    /// What the file declares of itself.
    case declaration
    /// The tags in the file's name.
    case name
    /// The look of a frame, or its proportions.
    case picture
    /// Nothing spoke of it: an ordinary picture is assumed.
    case nothing
    /// The user's choice.
    case choice
}

extension Presentation {
    /// This with the given parts taken from another.
    func taking(_ parts: Set<PresentationPart>, from other: Presentation) -> Presentation {
        var result = self
        if parts.contains(.projection) {
            result.projection = other.projection
            result.pose = other.pose
        }
        if parts.contains(.layout) {
            result.layout = other.layout
            result.packing = other.packing
            result.swapsEyes = other.swapsEyes
        }
        return result
    }

    /// The parts in which this is not as another.
    func parts(differingFrom other: Presentation) -> Set<PresentationPart> {
        var parts: Set<PresentationPart> = []
        if projection != other.projection || pose != other.pose { parts.insert(.projection) }
        if layout != other.layout || packing != other.packing || swapsEyes != other.swapsEyes { parts.insert(.layout) }
        return parts
    }
}

/// What a file is taken for without the user's word, and what each part of that
/// rests on.
struct PresentationReading: Equatable, Sendable {
    var presentation = Presentation()
    var projectionSource = PresentationSource.nothing
    var layoutSource = PresentationSource.nothing

    func source(of part: PresentationPart) -> PresentationSource {
        switch part {
        case .projection: projectionSource
        case .layout: layoutSource
        }
    }
}

/// What the tags people put into a file's name say (`_180_SBS`, `.HSBS.`, `360_TB`,
/// `_MKX200`); nil where they say nothing of it.
struct NameHints: Equatable, Sendable {
    var layout: StereoLayout?
    var swapsEyes: Bool?
    var packing: Packing?
    var projection: Projection?

    /// A number alone means nothing, and neither do letters that are a word elsewhere
    /// ("EAC" is a program that copies CDs, "BT" a way to download): a projection is
    /// only read from a tag that can be nothing else, or one that stands with a layout
    /// tag or "vr".
    init(fileNamed name: String) {
        let tokens = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        func has(_ words: String...) -> Bool { !tokens.isDisjoint(with: words) }

        if has("sbs", "hsbs", "fsbs", "lr", "rl", "3dh", "halfsbs", "fullsbs") {
            layout = .sideBySide
        } else if has("tb", "ou", "tab", "htab", "hou", "ftab", "fou", "3dv", "halfou", "fullou") {
            layout = .overUnder
        }
        if has("rl") { swapsEyes = true }
        // "BT" is bottom over top only where the name is about such a picture at all.
        if layout == nil, has("bt"), has("180", "360", "vr", "vr180", "vr360", "180vr", "360vr") {
            layout = .overUnder
            swapsEyes = true
        }
        if has("hsbs", "htab", "hou", "halfsbs", "halfou") { packing = .half }

        // Lens tags: one circle for each eye, side by side, as the players that
        // brought the tags up take them.
        let lenses: [(String, Double)] = [
            ("fisheye190", 190), ("rf52", 190), ("mkx200", 200), ("mkx220", 220), ("mkx22", 220), ("vrca220", 220),
            ("fisheye200", 200), ("fisheye220", 220), ("fisheye180", 180), ("f180", 180), ("180f", 180),
        ]
        if let lens = lenses.first(where: { tokens.contains($0.0) }) {
            projection = .fisheye(fieldOfView: lens.1)
            if layout == nil { layout = .sideBySide }
            return
        }
        let isMarked = layout != nil || has("vr")
        if has("eac360", "360eac") || (has("eac") && isMarked && has("360")) {
            projection = .cubemap(.equiAngular, inset: 0)
        } else if has("cubemap", "c3x2") || (has("cube") && isMarked && has("360")) {
            projection = .cubemap(.standard, inset: 0)
        } else if has("fisheye") && isMarked {
            projection = .fisheye(fieldOfView: 180)
        } else if has("vr180", "180vr") || (isMarked && has("180")) {
            projection = .equirectangular180
        } else if has("vr360", "360vr") || (isMarked && has("360")) {
            projection = .equirectangular360
        }
    }
}

/// What a file declares of its picture in its container, as mpv passes it on (the
/// `demux-…` properties of the video track). Every part is nil where the file says
/// nothing.
struct PictureDeclaration: Codable, Equatable, Sendable {
    /// How the eyes are packed, as a `stereo-in` name: `mono`, `sbs2l`, `ab2l`, ...
    var stereoMode: String?
    /// `rectilinear`, `equirectangular`, `equirectangular-tile`, `half-equirectangular`,
    /// `cubemap`, `fisheye`, `parametric-immersive`, `mesh` or `unknown`.
    var projection: String?
    var region: SphereRegion?
    var pose: SpherePose?
    /// The number of a cubemap's arrangement, and the pixels unused at each edge of
    /// each of its faces.
    var cubeLayout: Int?
    var cubePadding: Int?
    /// Degrees across one eye's picture.
    var horizontalFieldOfView: Double?

    var isEmpty: Bool { self == PictureDeclaration() }
}

extension PictureDeclaration {
    /// What the container says of a video track's picture, from the `demux-…`
    /// properties Yoru's libmpv has for the track. Nil where it says nothing.
    ///
    /// - Parameters: Each reads one property of the track by its name, as text, as a
    ///   number or as a whole number.
    init?(string: (String) -> String?, double: (String) -> Double?, int: (String) -> Int?) {
        self.init()
        stereoMode = string("demux-stereo-mode")
        projection = string("demux-projection")
        horizontalFieldOfView = double("demux-horizontal-fov")
        cubeLayout = int("demux-projection-layout")
        cubePadding = int("demux-projection-padding")
        if let left = double("demux-projection-bound-left"), let top = double("demux-projection-bound-top"),
           let right = double("demux-projection-bound-right"), let bottom = double("demux-projection-bound-bottom") {
            region = SphereRegion(left: left, top: top, right: right, bottom: bottom)
        }
        if let yaw = double("demux-projection-yaw"), let pitch = double("demux-projection-pitch"),
           let roll = double("demux-projection-roll") {
            pose = SpherePose(yaw: yaw, pitch: pitch, roll: roll)
        }
        if isEmpty { return nil }
    }
}

/// A whole frame squeezed into a small square of brightness values, rows from the top:
/// enough to tell whether its two halves show the same thing.
struct FrameSample: Equatable, Sendable, Codable {
    static let side = 32
    /// `side` rows of `side` values.
    var luma: [UInt8]

    init(luma: [UInt8]) {
        self.luma = luma
    }

    // As one piece of data, not a number for each value.
    init(from decoder: any Decoder) throws {
        luma = Array(try decoder.singleValueContainer().decode(Data.self))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Data(luma))
    }

    /// How alike the two halves along one axis are, from -1 to 1; 0 where a half shows
    /// nothing to compare. Each line across the split is taken about its own mean in
    /// either half, so that what most pictures share between their halves anyway (sky
    /// above, ground below) counts for nothing, and only detail in the same place does.
    func likeness(of layout: StereoLayout) -> Double {
        compare(layout) { half in half.map { line in line.map { $0 - Self.mean(line) } } }
    }

    /// The same with what all lines have in common taken out as well: upright bars and
    /// even gradients are alike in both halves of many a single picture, and count for
    /// nothing here.
    func likenessOfDetail(of layout: StereoLayout) -> Double {
        compare(layout) { half in
            let across = half[0].indices.map { step in Self.mean(half.map { $0[step] }) }
            let whole = Self.mean(across)
            return half.map { line in
                let mean = Self.mean(line)
                return line.indices.map { line[$0] - mean - across[$0] + whole }
            }
        }
    }

    private static func mean(_ values: [Double]) -> Double {
        values.reduce(0, +) / Double(values.count)
    }

    /// The correlation of the two halves, each prepared by `reduced`.
    private func compare(_ layout: StereoLayout, reduced: ([[Double]]) -> [[Double]]) -> Double {
        guard layout != .mono, luma.count == Self.side * Self.side else { return 0 }
        let side = Self.side, half = side / 2
        // Side by side the lines are rows, split left and right; over and under they
        // are columns, split top and bottom.
        let lines = (0..<side).map { line in
            (0..<side).map { step in Double(layout == .sideBySide ? luma[line * side + step] : luma[step * side + line]) }
        }
        let first = reduced(lines.map { Array($0[..<half]) }).flatMap(\.self)
        let second = reduced(lines.map { Array($0[half...]) }).flatMap(\.self)
        let count = Double(first.count)
        let firstPower = first.reduce(0) { $0 + $1 * $1 }, secondPower = second.reduce(0) { $0 + $1 * $1 }
        // Under two steps of brightness there is only noise.
        guard firstPower / count >= 4, secondPower / count >= 4 else { return 0 }
        return zip(first, second).reduce(0) { $0 + $1.0 * $1.1 } / (firstPower * secondPower).squareRoot()
    }

    /// Whether the top and bottom rows are each of one brightness while the frame as a
    /// whole is not: in an equirectangular picture each of them is a single point, the
    /// pole, drawn out across the whole width.
    var hasPoles: Bool {
        guard luma.count == Self.side * Self.side else { return false }
        func spread(_ values: ArraySlice<UInt8>) -> Double {
            let mean = values.reduce(0) { $0 + Double($1) } / Double(values.count)
            return (values.reduce(0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(values.count)).squareRoot()
        }
        return spread(luma[...]) > 10 && spread(luma[..<Self.side]) < 2 && spread(luma[(luma.count - Self.side)...]) < 2
    }
}

extension Presentation {
    // Measured on frames 32 across: the halves of stereo frames came to 0.62 and more,
    // those of ordinary ones to 0.38 at most.
    private static let likeHalves = 0.55
    // How much more alike than the other pair the halves have to be: a frame of one
    // repeated pattern is like itself both ways.
    private static let likenessLead = 0.25
    // How alike their detail has to be besides. Ordinary frames of upright bars came to
    // 0.99 by the first measure and to 0.19 at most by this one; stereo frames to 0.37
    // and more, pairs cut from films to 0.65 and more.
    private static let likeDetail = 0.3

    /// What a file is taken for until the user says otherwise, each part from the best
    /// that speaks of it: what the file declares, then its name, then the look of a
    /// frame and its proportions. Wrong now and then, so never remembered.
    ///
    /// - Parameters:
    ///   - frameWidth, frameHeight: The frame's size, or 0 while it is not known.
    ///   - sample: A frame of the file, if one was decoded.
    static func suggested(
        forFileNamed name: String, declaration: PictureDeclaration = PictureDeclaration(),
        frameWidth: Int = 0, frameHeight: Int = 0, sample: FrameSample? = nil
    ) -> Presentation {
        reading(
            ofFileNamed: name, declaration: declaration, frameWidth: frameWidth, frameHeight: frameHeight, sample: sample
        ).presentation
    }

    /// The same, with what each part rests on.
    static func reading(
        ofFileNamed name: String, declaration: PictureDeclaration = PictureDeclaration(),
        frameWidth: Int = 0, frameHeight: Int = 0, sample: FrameSample? = nil
    ) -> PresentationReading {
        let hints = NameHints(fileNamed: name)
        var result = Presentation()
        var layoutSource = PresentationSource.nothing
        func read(_ projectionSource: PresentationSource) -> PresentationReading {
            PresentationReading(presentation: result, projectionSource: projectionSource, layoutSource: layoutSource)
        }

        // How the eyes are packed. A file that calls itself one picture is believed
        // over nothing, and not over a name that says two: such a mark is often only
        // the default of whatever wrote the file.
        let declared: (StereoLayout, Bool)? = switch declaration.stereoMode {
        case "sbs2l": (.sideBySide, false)
        case "sbs2r": (.sideBySide, true)
        case "ab2l": (.overUnder, false)
        case "ab2r": (.overUnder, true)
        default: nil
        }
        var layoutIsKnown = true
        if let declared {
            (result.layout, result.swapsEyes) = declared
            layoutSource = .declaration
        } else if let layout = hints.layout {
            result.layout = layout
            result.swapsEyes = hints.swapsEyes ?? false
            layoutSource = .name
        } else if declaration.stereoMode == "mono" {
            result.layout = .mono
            layoutSource = .declaration
        } else if let sample {
            let sideBySide = sample.likeness(of: .sideBySide), overUnder = sample.likeness(of: .overUnder)
            if sideBySide >= likeHalves, sideBySide - overUnder >= likenessLead,
               sample.likenessOfDetail(of: .sideBySide) >= likeDetail {
                result.layout = .sideBySide
                layoutSource = .picture
            } else if overUnder >= likeHalves, overUnder - sideBySide >= likenessLead,
                      sample.likenessOfDetail(of: .overUnder) >= likeDetail {
                result.layout = .overUnder
                layoutSource = .picture
            }
        } else {
            layoutIsKnown = false
        }
        if let packing = hints.packing, result.layout != .mono { result.packing = packing }

        // One eye's picture as it lies in the frame.
        let hasSize = frameWidth > 0 && frameHeight > 0
        let aspect = hasSize ? Double(frameWidth) / Double(frameHeight) : 0
        let eye = switch result.layout {
        case .mono: aspect
        case .sideBySide: aspect / 2
        case .overUnder: aspect * 2
        }
        func isNear(_ value: Double, _ target: Double) -> Bool { abs(value / target - 1) <= 0.06 }

        // The surface.
        var projectionIsKnown = true
        switch declaration.projection {
        case "rectilinear":
            result.projection = .flat
        case "half-equirectangular":
            result.projection = .equirectangular180
        case "equirectangular-tile":
            if let region = declaration.region, region.isValid {
                result.projection = .equirectangular(region)
            } else {
                projectionIsKnown = false
            }
        case "equirectangular":
            // The older marks cannot say that only the front half is there: a picture
            // as wide as it is high is that half, whatever else is said.
            if hints.projection == .equirectangular180 || (hasSize && isNear(eye, 1)) {
                result.projection = .equirectangular180
            } else {
                result.projection = .equirectangular360
            }
        case "fisheye":
            let field = declaration.horizontalFieldOfView ?? 180
            result.projection = .fisheye(fieldOfView: min(max(field, Projection.fisheyeRange.lowerBound), Projection.fisheyeRange.upperBound))
        case "cubemap" where declaration.cubeLayout == 0:
            // The padding is in pixels of a face, which is a third of an eye's width.
            let face = hasSize ? Double(frameWidth) / (result.layout == .sideBySide ? 6 : 3) : 0
            let inset = face > 0 ? Double(declaration.cubePadding ?? 0) / face : 0
            result.projection = .cubemap(.standard, inset: (0..<0.5).contains(inset) ? inset : 0)
        default:
            // Nothing declared, or a surface that cannot be drawn yet.
            projectionIsKnown = false
        }
        if projectionIsKnown {
            if result.isImmersive { result.pose = declaration.pose }
            return read(.declaration)
        }
        if let projection = hints.projection {
            result.projection = projection
            return read(.name)
        }
        guard hasSize, layoutIsKnown else { return read(.nothing) }
        // By the proportions: an equirectangular picture is twice as wide as high all
        // around, square for half.
        switch result.layout {
        case .mono:
            // Phones film 2:1 as well: only with the poles to be seen.
            if isNear(eye, 2), sample?.hasPoles == true { result.projection = .equirectangular360 }
        case .sideBySide:
            if isNear(eye, 1) {
                result.projection = .equirectangular180
            } else if isNear(eye, 2) {
                result.projection = .equirectangular360
            } else if eye < 1.2, hints.packing == nil {
                // No film is that narrow: each eye was squeezed into half a frame.
                result.packing = .half
            }
        case .overUnder:
            if isNear(eye, 2) {
                result.projection = .equirectangular360
            } else if isNear(eye, 1) {
                result.projection = .equirectangular180
            } else if eye > 2.8, hints.packing == nil {
                // Nor that wide.
                result.packing = .half
            }
        }
        return read(result.isImmersive ? .picture : .nothing)
    }

    /// Whether a file declares a surface that is not drawn yet, and which.
    static func undrawnProjection(in declaration: PictureDeclaration) -> String? {
        switch declaration.projection {
        case "parametric-immersive", "mesh", "unknown": declaration.projection
        case "cubemap" where declaration.cubeLayout != 0: "cubemap"
        case "equirectangular-tile" where declaration.region?.isValid != true: "equirectangular-tile"
        default: nil
        }
    }
}

/// The presentation chosen for each file, kept by the location it is played from.
enum PresentationStore {
    private static let key = "presentations"
    // Enough for a library; the oldest go first.
    private static let capacity = 500

    private struct Entry: Codable {
        var location: String
        var presentation: Presentation
        /// The parts the user chose; nil in what an earlier version wrote, which
        /// remembered the whole.
        var parts: Set<PresentationPart>?
    }

    /// What the user chose for a file: the parts they set, in a whole presentation
    /// whose other parts are only what the file was taken for then.
    struct Choice: Equatable {
        var presentation: Presentation
        var parts: Set<PresentationPart>
    }

    static func choice(forLocation location: String, in defaults: UserDefaults = .standard) -> Choice? {
        entries(in: defaults).last { $0.location == location }.map(choice(of:))
    }

    static func save(_ choice: Choice, forLocation location: String, in defaults: UserDefaults = .standard) {
        var entries = entries(in: defaults).filter { $0.location != location }
        entries.append(Entry(location: location, presentation: choice.presentation, parts: choice.parts))
        write(Array(entries.suffix(capacity)), in: defaults)
    }

    /// Lets go of what was chosen for a file.
    static func forget(location: String, in defaults: UserDefaults = .standard) {
        write(entries(in: defaults).filter { $0.location != location }, in: defaults)
    }

    /// What the user chose, for every file by its location.
    static func choices(in defaults: UserDefaults = .standard) -> [String: Choice] {
        entries(in: defaults).reduce(into: [:]) { $0[$1.location] = choice(of: $1) }
    }

    private static func choice(of entry: Entry) -> Choice {
        Choice(presentation: entry.presentation, parts: entry.parts ?? Set(PresentationPart.allCases))
    }

    /// Lets go of what was chosen for every file.
    static func forgetAll(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }

    private static func write(_ entries: [Entry], in defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
        }
    }

    /// One that cannot be read (written by a later version, say) is left out, and the
    /// others stay.
    private struct Readable: Decodable {
        var entry: Entry?

        init(from decoder: Decoder) throws {
            entry = try? Entry(from: decoder)
        }
    }

    private static func entries(in defaults: UserDefaults) -> [Entry] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return ((try? JSONDecoder().decode([Readable].self, from: data)) ?? []).compactMap(\.entry)
    }
}
