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

/// What surface the picture belongs on.
enum Projection: String, Codable, CaseIterable, Identifiable, Sendable {
    /// A flat screen.
    case flat
    /// Equirectangular, half a sphere in front of the viewer.
    case dome180
    /// Equirectangular, all around.
    case sphere360
    var id: Self { self }
}

/// What a file's frames are, as far as showing them goes. None of it can be read off the
/// frame's size: two files of the same size and layout can differ in packing alone. So it
/// is the user's choice, remembered for the file. Until they choose it is a guess: from
/// the tags in the file's name, or else from what the file says of itself and how a
/// frame of it looks.
///
/// Where the picture is shown, in a window or around the viewer, is not part of this.
struct Presentation: Codable, Equatable, Sendable {
    var projection = Projection.flat
    var layout = StereoLayout.mono
    var packing = Packing.full
    var swapsEyes = false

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

    /// A guess from the tags people put into file names (`_180_SBS`, `.HSBS.`, `360_TB`).
    /// A number alone means nothing: a projection is only read from one that stands with
    /// a layout tag or "vr".
    static func suggested(forFileNamed name: String) -> Presentation {
        let tokens = Set(name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        var result = Presentation()
        let sideBySide: Set = ["sbs", "hsbs", "fsbs", "lr", "3dh", "halfsbs", "fullsbs"]
        let overUnder: Set = ["tb", "ou", "tab", "htab", "hou", "ftab", "fou", "3dv", "halfou", "fullou"]
        let half: Set = ["hsbs", "htab", "hou", "halfsbs", "halfou"]
        if !tokens.isDisjoint(with: sideBySide) {
            result.layout = .sideBySide
        } else if !tokens.isDisjoint(with: overUnder) {
            result.layout = .overUnder
        }
        if !tokens.isDisjoint(with: half) {
            result.packing = .half
        }
        let isMarked = result.layout != .mono || tokens.contains("vr")
        if tokens.contains("vr180") || tokens.contains("180vr") || (isMarked && tokens.contains("180")) {
            result.projection = .dome180
        } else if tokens.contains("vr360") || tokens.contains("360vr") || (isMarked && tokens.contains("360")) {
            result.projection = .sphere360
        }
        return result
    }
}

/// A whole frame squeezed into a small square of brightness values, rows from the top:
/// enough to tell whether its two halves show the same thing.
struct FrameSample: Equatable, Sendable {
    static let side = 32
    /// `side` rows of `side` values.
    var luma: [UInt8]

    /// How alike the two halves along one axis are, from -1 to 1; 0 where a half shows
    /// nothing to compare. Each line across the split is taken about its own mean in
    /// either half, so that what most pictures share between their halves anyway (sky
    /// above, ground below) counts for nothing, and only detail in the same place does.
    func likeness(of layout: StereoLayout) -> Double {
        guard layout != .mono, luma.count == Self.side * Self.side else { return 0 }
        let side = Self.side, half = side / 2
        var first: [Double] = [], second: [Double] = []
        for line in 0..<side {
            // Side by side the lines are rows, split left and right; over and under
            // they are columns, split top and bottom.
            let values = (0..<side).map { step in
                Double(layout == .sideBySide ? luma[line * side + step] : luma[step * side + line])
            }
            for part in [values[..<half], values[half...]] {
                let mean = part.reduce(0, +) / Double(half)
                let centered = part.map { $0 - mean }
                if part.startIndex == 0 { first += centered } else { second += centered }
            }
        }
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

    /// A guess for a file whose name says nothing, from the stereo mode it declares
    /// (mpv's `stereo-in`: Matroska's StereoMode, MP4's `st3d`), or else from whether the
    /// halves of a frame show the same thing; and from the frame's proportions, which is
    /// where the projection comes from. Wrong now and then, so never remembered.
    ///
    /// - Parameter sample: A frame of the file, if one could be decoded.
    static func suggested(frameWidth: Int, frameHeight: Int, stereoMode: String?, sample: FrameSample?) -> Presentation {
        var result = Presentation()
        guard frameWidth > 0, frameHeight > 0 else { return result }
        switch stereoMode {
        case "sbs2l": result.layout = .sideBySide
        case "sbs2r": (result.layout, result.swapsEyes) = (.sideBySide, true)
        case "ab2l": result.layout = .overUnder
        case "ab2r": (result.layout, result.swapsEyes) = (.overUnder, true)
        default:
            guard let sample else { break }
            let sideBySide = sample.likeness(of: .sideBySide), overUnder = sample.likeness(of: .overUnder)
            if sideBySide >= likeHalves, sideBySide - overUnder >= likenessLead {
                result.layout = .sideBySide
            } else if overUnder >= likeHalves, overUnder - sideBySide >= likenessLead {
                result.layout = .overUnder
            }
        }
        let aspect = Double(frameWidth) / Double(frameHeight)
        // An equirectangular picture is twice as wide as high all around, square for half.
        func isNear(_ value: Double, _ target: Double) -> Bool { abs(value / target - 1) <= 0.06 }
        switch result.layout {
        case .mono:
            // Phones film 2:1 as well: only with the poles to be seen.
            if isNear(aspect, 2), sample?.hasPoles == true { result.projection = .sphere360 }
        case .sideBySide:
            let eye = aspect / 2
            if isNear(eye, 1) {
                result.projection = .dome180
            } else if isNear(eye, 2) {
                result.projection = .sphere360
            } else if eye < 1.2 {
                // No film is that narrow: each eye was squeezed into half a frame.
                result.packing = .half
            }
        case .overUnder:
            let eye = aspect * 2
            if isNear(eye, 2) {
                result.projection = .sphere360
            } else if isNear(eye, 1) {
                result.projection = .dome180
            } else if eye > 2.8 {
                // Nor that wide.
                result.packing = .half
            }
        }
        return result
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
    }

    static func presentation(forLocation location: String, in defaults: UserDefaults = .standard) -> Presentation? {
        entries(in: defaults).last { $0.location == location }?.presentation
    }

    static func save(_ presentation: Presentation, forLocation location: String, in defaults: UserDefaults = .standard) {
        var entries = entries(in: defaults).filter { $0.location != location }
        entries.append(Entry(location: location, presentation: presentation))
        if let data = try? JSONEncoder().encode(Array(entries.suffix(capacity))) {
            defaults.set(data, forKey: key)
        }
    }

    private static func entries(in defaults: UserDefaults) -> [Entry] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
}
