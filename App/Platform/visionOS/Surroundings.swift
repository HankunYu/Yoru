import DeveloperToolsSupport
import SwiftUI

/// What is around a flat picture in the space.
enum Surroundings: String, CaseIterable, Identifiable {
    /// Nothing at all.
    case black
    /// A dark hall the picture lights; see `Gallery`.
    case gallery
    /// A dry lake bed at night; see `Desert`.
    case desert

    var id: Self { self }

    /// Where the picture hangs, and how large. In the hall it is far enough for the walls and
    /// the floor it lights to be seen beside it, and must stay clear of the floor. On the
    /// lake bed, which makes room by itself, it is near enough to light the ground before
    /// the viewer, and can be made as wide as they like.
    func screen(grownTo width: Float) -> ScreenFit {
        switch self {
        case .black: ScreenFit(distance: 4)
        case .gallery: ScreenFit(distance: 9, ground: GalleryPlan.lowerFloor)
        case .desert: ScreenFit(grownTo: width, foot: 0.5 - DesertPlan.bed)
        }
    }

    /// Whether there is room for the picture to grow.
    var isOpen: Bool { self == .desert }

    var name: LocalizedStringKey {
        switch self {
        case .black: "Black"
        case .gallery: "Gallery"
        case .desert: "Desert"
        }
    }

    /// What it looks like, for choosing it; nil where there is nothing to see.
    var picture: ImageResource? {
        switch self {
        case .black: nil
        case .gallery: .galleryScene
        case .desert: .desertScene
        }
    }

    /// Whether the app builds what is around the picture.
    var isBuilt: Bool { self != .black }

    @MainActor
    func makeScenery() -> (any Scenery)? {
        switch self {
        case .black: nil
        case .gallery: Gallery()
        case .desert: Desert()
        }
    }
}
