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
/// is the user's choice, remembered for the file, with the file's name as a first guess.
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
