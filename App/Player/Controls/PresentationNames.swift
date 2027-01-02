import Foundation

/// What the parts of a presentation are called where the user reads and chooses them.
enum PresentationNames {
    /// What a part rests on, in a word; while the file is still being looked into,
    /// that it is.
    @MainActor
    static func source(of part: PresentationPart, in picture: FilePresentation) -> String {
        let source = picture.source(of: part)
        if source != .choice, picture.isUnread { return String(localized: "Reading…") }
        return switch source {
        case .declaration: String(localized: "From the File")
        case .name: String(localized: "From the File Name")
        case .picture: String(localized: "From the Picture")
        case .nothing: String(localized: "Default")
        case .choice: String(localized: "Adjusted")
        }
    }

    static func name(of kind: ProjectionKind) -> String {
        switch kind {
        case .flat: String(localized: "Flat")
        case .equirectangular180: String(localized: "180° Equirectangular")
        case .equirectangular360: String(localized: "360° Equirectangular")
        case .fisheye: String(localized: "Fisheye")
        case .cubemap: String(localized: "360° Cubemap")
        case .equiAngularCubemap: String(localized: "360° Equi-Angular Cubemap (EAC)")
        }
    }

    /// A projection with what it is set to.
    static func name(of projection: Projection) -> String {
        switch projection {
        case .fisheye(let fieldOfView):
            "\(name(of: .fisheye)) \(fieldOfView.formatted())°"
        case .equirectangular(let region) where projection.kind == nil:
            // A part of the sphere that only a file declares.
            String(localized: "\(Int(region.longitudeSpan.rounded()))° Equirectangular")
        default:
            projection.kind.map(name(of:)) ?? ""
        }
    }

    /// How far around the viewer a picture reaches, in a word for a label; nil for a flat
    /// one. A fisheye sees a little more than half, and is called 180° all the same.
    static func reach(of projection: Projection) -> String? {
        if case .fisheye = projection { return "180°" }
        return projection.horizontalSpan.map { "\(Int($0.span.rounded()))°" }
    }

    static func name(of layout: StereoLayout) -> String {
        switch layout {
        case .mono: String(localized: "Mono (2D)")
        case .sideBySide: String(localized: "Side by Side (SBS)")
        case .overUnder: String(localized: "Top-Bottom (TB)")
        }
    }

    /// Which eye comes first, said for the layout it is in.
    static func eyeOrder(of presentation: Presentation) -> String {
        switch (presentation.layout, presentation.swapsEyes) {
        case (.overUnder, true): String(localized: "Right Eye on Top")
        case (.overUnder, false): String(localized: "Left Eye on Top")
        case (_, true): String(localized: "Right Eye on the Left")
        case (_, false): String(localized: "Left Eye on the Left")
        }
    }

    /// The layout with what else is set of it, the eyes' order only where it is not
    /// the usual.
    static func summary(of presentation: Presentation) -> String {
        guard presentation.layout != .mono else { return name(of: .mono) }
        var parts = [name(of: presentation.layout)]
        if presentation.packing == .half {
            parts.append(presentation.layout == .sideBySide ? String(localized: "Half Width") : String(localized: "Half Height"))
        }
        if presentation.swapsEyes { parts.append(eyeOrder(of: presentation)) }
        return parts.joined(separator: " · ")
    }
}
