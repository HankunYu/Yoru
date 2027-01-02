import Metal
import QuartzCore
import RealityKit

/// The picture's screen in a scenery's own measure: meters, with the viewer at x = z = 0
/// looking along -z and the floor under them at y = 0.
struct SceneryScreen: Equatable {
    var center: SIMD3<Float>
    /// Half the picture's width and height, as vectors.
    var right: SIMD3<Float>
    var up: SIMD3<Float>

    var normal: SIMD3<Float> { simd_normalize(simd_cross(right, up)) }
}

/// The same as the kernels have it; see `PictureScreen` in PictureLight.h.
struct ScreenData {
    var center, right, up, normal: SIMD4<Float>

    init(_ screen: SceneryScreen) {
        center = SIMD4(screen.center, 0)
        right = SIMD4(screen.right, 0)
        up = SIMD4(screen.up, 0)
        normal = SIMD4(screen.normal, 0)
    }
}

/// A place built around the screen, dark but for what the picture in it lights.
@MainActor
protocol Scenery: AnyObject {
    var root: Entity { get }

    /// Makes what is under `root`. Called once, before anything else.
    func build() async throws

    /// How far the place lies below where it is built, for a screen that would not fit.
    func drop(for screen: SceneryScreen) -> Float

    /// Lights it by the picture, given as the colors of `PictureTiles`.
    func light(_ colors: [SIMD4<Float>], screen: SceneryScreen, visible: Float)
}

extension Scenery {
    func drop(for screen: SceneryScreen) -> Float { 0 }
}

/// Shows one scenery at a time and lets the picture light it: reads the picture, follows
/// it softly, and brings the place out of the dark when it comes.
@MainActor
final class SceneryStage {
    let root = Entity()

    /// How fast the light follows the picture, in seconds.
    private static let smoothing = 0.12
    /// How long a place takes to come out of the dark.
    private static let rise = 0.8

    private struct Look: Equatable {
        var screen: SceneryScreen
        var visible: Float
    }

    private let host: FrameTargetHost
    // Those built so far: going back to one is at once.
    private var built: [Surroundings: any Scenery] = [:]
    private var building: [Surroundings: Task<Void, Never>] = [:]
    private var kind: Surroundings?
    private var geometry: PictureGeometry?
    private var tiles: PictureTiles?
    // Counts the readers: what an earlier one still brings is of another picture.
    private var reader = 0
    // Where the picture hangs over the real floor.
    private var placed: SceneryScreen?
    private var drawn: Look?
    // What the picture is, and what the light has come to.
    private var wanted = [SIMD4<Float>](repeating: .zero, count: PictureTiles.count)
    private var shown = [SIMD4<Float>](repeating: .zero, count: PictureTiles.count)
    // How far the place has come out of the dark, once the first picture is read.
    private var risen: Double?
    private var following: Task<Void, Never>?

    private var scenery: (any Scenery)? { kind.flatMap { built[$0] } }

    init(host: FrameTargetHost) {
        self.host = host
    }

    /// Shows this place lit by this picture, or takes it away without one of them.
    func show(_ kind: Surroundings?, geometry: PictureGeometry?) {
        let kind = geometry == nil ? nil : kind, geometry = kind == nil ? nil : geometry
        guard kind != self.kind || geometry != self.geometry else { return }
        if kind != self.kind { leave() }
        self.kind = kind
        self.geometry = geometry
        host.removeSampler(tiles)
        tiles = nil
        reader += 1
        guard let kind, let geometry else { return }
        build(kind)
        do {
            guard let device = MTLCreateSystemDefaultDevice() else { throw CocoaError(.featureUnsupported) }
            let tiles = try PictureTiles(device: device, geometry: geometry) { [weak self, reader] colors in
                guard let self, reader == self.reader else { return }
                read(colors)
            }
            self.tiles = tiles
            host.setSampler(tiles)
        } catch {
            Log.player.error("The surroundings cannot follow the picture: \(error, privacy: .public)")
        }
    }

    /// The screen's place over the real floor changed.
    func place(_ screen: SceneryScreen) {
        placed = screen
        follow()
    }

    private func leave() {
        scenery?.root.isEnabled = false
        following?.cancel()
        following = nil
        wanted = wanted.map { _ in .zero }
        shown = wanted
        drawn = nil
        risen = nil
    }

    private func build(_ kind: Surroundings) {
        guard built[kind] == nil, building[kind] == nil, let scenery = kind.makeScenery() else { return }
        building[kind] = Task { [weak self] in
            do {
                scenery.root.isEnabled = false
                try await scenery.build()
                self?.root.addChild(scenery.root)
                self?.built[kind] = scenery
                self?.follow()
            } catch {
                Log.player.error("Building the surroundings failed: \(error, privacy: .public)")
                Log.scene("Building \(kind) failed: \(error)")
            }
            self?.building[kind] = nil
        }
    }

    private func read(_ colors: [SIMD4<Float>]) {
        wanted = colors
        // The light of the first picture is there from the start; it is the place that comes.
        if risen == nil {
            shown = colors
            risen = 0
        }
        follow()
    }

    /// Brings the light to where the picture is, and rests once it is there: a paused
    /// picture costs nothing.
    private func follow() {
        guard following == nil, scenery != nil else { return }
        following = Task { [weak self] in
            var last = CACurrentMediaTime()
            while !Task.isCancelled, let self {
                let now = CACurrentMediaTime()
                let isThere = step(by: now - last)
                last = now
                if isThere { break }
                try? await Task.sleep(for: .milliseconds(20))
            }
            if !Task.isCancelled { self?.following = nil }
        }
    }

    private func step(by time: Double) -> Bool {
        guard let scenery, let placed, let risen else { return true }
        let part = Float(1 - exp(-time / Self.smoothing))
        // Seen only once its light is drawn: its map still has that of the last time.
        if risen > 0 { scenery.root.isEnabled = true }
        let before = shown
        let come = min(risen + min(time, 0.1) / Self.rise, 1)
        self.risen = come
        var isThere = come == 1
        for index in wanted.indices {
            let rest = wanted[index] - shown[index]
            if simd_reduce_max(simd_abs(rest)) > 0.002 {
                shown[index] += rest * part
                isThere = false
            } else {
                shown[index] = wanted[index]
            }
        }
        var screen = placed
        let drop = scenery.drop(for: screen)
        scenery.root.position.y = -drop
        screen.center.y += drop
        let look = Look(screen: screen, visible: Float(come * come * (3 - 2 * come)))
        // The same picture again, as while it is paused, is no reason to work it out again.
        if shown != before || look != drawn {
            scenery.light(shown, screen: screen, visible: look.visible)
            drawn = look
        }
        return isThere
    }
}
