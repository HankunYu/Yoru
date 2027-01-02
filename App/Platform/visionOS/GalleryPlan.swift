import simd

/// The hall as it is built: rectangles, in meters. The viewer sits at x = z = 0 looking
/// along -z, with the real floor at y = 0.
///
/// A wide platform at the height of the real floor, so that the feet stand where they
/// seem to, reaches to just ahead of the viewer. Beyond its edge the floor lies lower and
/// the walls step in: two large blocks, whose faces towards the viewer stay dark between
/// the walls the picture lights. Nothing closes the hall ahead.
///
/// Over the viewer the hall is higher than beyond the step: the picture can be brought all
/// the way overhead, for one who lies, and swings up inside it.
enum GalleryPlan {
    /// What a surface is made of. Told apart by grain and by how light they are, not by hue.
    enum Material: UInt32, CaseIterable {
        /// The walls and the ceiling: cast, with the marks of the forms.
        case concrete
        /// The lower floor.
        case polishedStone
        /// The platform, which hardly gives any light back.
        case matteStone

        /// How far one drawing of it spans before it repeats, and its texels.
        var span: Float { self == .matteStone ? 2.4 : 4.8 }
        var texels: Int { self == .concrete ? 2048 : 1024 }
    }

    struct Patch {
        var origin: SIMD3<Float>
        /// The whole edges from the origin; the patch faces along `across` × `up`.
        var across: SIMD3<Float>
        var up: SIMD3<Float>
        var material: Material
        /// The part of the light a surface gives back.
        var albedo: Float
        /// Which edges meet another surface in a corner, where less light gets to: 1 or
        /// 0 for the start and end of `across`, then of `up`.
        var corners: SIMD4<Float> = .zero
        /// How the unevenness of the surface takes the light, which comes along `across`
        /// or against it: the sign says which.
        var bump: Float = 0

        var normal: SIMD3<Float> { simd_normalize(simd_cross(across, up)) }
    }

    static let halfWidth: Float = 9.5
    /// Half the width beyond the step.
    static let halfThroat: Float = 7.2
    /// Where the walls step in: at the rim of what is seen while looking at the picture,
    /// with a strip of lit wall between it and the picture.
    static let step: Float = -7
    /// The curb along the platform's edge: where it begins and ends, and its height. The
    /// platform's thickness could not be seen from behind its edge; the curb's can. Low
    /// enough to stay under the picture for a viewer who lies.
    static let curb: ClosedRange<Float> = -1.5 ... -1.15
    static let curbHeight: Float = 0.1
    /// Over the viewer. The corners of the picture swing 9.6 m about the eyes, which are
    /// 1.9 m up at the most; the rest keeps the ceiling clear of it.
    static let height: Float = 14.4
    /// Beyond the step, where the picture hangs while it is level or nearly so.
    static let throatHeight: Float = 10
    /// Low enough for a dark gap between it and the picture.
    static let lowerFloor: Float = -3.6
    static let back: Float = 11
    /// Past this hardly any light falls: the picture hangs before it and shines the other
    /// way.
    static let lit: Float = -13
    static let end: Float = -42

    /// One upright slot in each lit wall, which shows how thick the walls are.
    private static let slot: ClosedRange<Float> = -7.75 ... -7.63
    private static let slotDepth: Float = 0.25
    /// The edges are taken off: it is there that stone catches light.
    private static let bevel: Float = 0.025

    private static let wall: Float = 0.16
    private static let floor: Float = 0.10
    private static let platform: Float = 0.045
    private static let ceiling: Float = 0.06

    static let patches: [Patch] = platformPatches + hallPatches + throatPatches

    private static let platformPatches: [Patch] = {
        let w = halfWidth, near = curb.upperBound, far = curb.lowerBound, top = curbHeight
        // The curb's front edge falls off gently, so that it is seen from behind.
        let run: Float = 0.035, fall: Float = 0.015
        func strip(_ z: Float, _ y: Float, _ up: SIMD3<Float>, _ corners: SIMD4<Float> = .zero) -> Patch {
            Patch(origin: [-w, y, z], across: [2 * w, 0, 0], up: up, material: .matteStone, albedo: platform, corners: corners)
        }
        return [
            // Apart, for the curb's shadow, which takes a finer light map.
            strip(back, 0, [0, 0, near + 1.6 - back], [1, 1, 1, 0]),
            strip(near + 1.6, 0, [0, 0, -1.6], [1, 1, 0, 1]),
            strip(near, 0, [0, top - bevel / 2, 0], [0, 0, 1, 0]),
            strip(near, top - bevel / 2, [0, bevel / 2, -bevel / 2]),
            strip(near - bevel / 2, top, [0, 0, far + run - near + bevel / 2]),
            strip(far + run, top, [0, -fall, -run]),
        ]
    }()

    /// The part around the viewer, up to the step.
    private static let hallPatches: [Patch] = {
        let w = halfWidth, t = halfThroat, low = lowerFloor, tall = height - low, rear = back - step
        return [
            Patch(origin: [-w, low, curb.lowerBound], across: [2 * w, 0, 0], up: [0, 0, step - curb.lowerBound], material: .polishedStone, albedo: floor, corners: [1, 1, 1, 0]),
            Patch(origin: [w, low, back], across: [-2 * w, 0, 0], up: [0, tall, 0], material: .concrete, albedo: wall, corners: [1, 1, 0, 1]),
            Patch(origin: [-w, height, step], across: [2 * w, 0, 0], up: [0, 0, rear], material: .concrete, albedo: ceiling, corners: [1, 1, 0, 1]),
            Patch(origin: [-w, low, back], across: [0, 0, -rear], up: [0, tall, 0], material: .concrete, albedo: wall, corners: [1, 1, 1, 1], bump: -1),
            Patch(origin: [w, low, step], across: [0, 0, rear], up: [0, tall, 0], material: .concrete, albedo: wall, corners: [1, 1, 1, 1], bump: 1),
            // The faces of the step, and the one over the way through.
            Patch(origin: [-w, low, step], across: [w - t - bevel, 0, 0], up: [0, tall, 0], material: .concrete, albedo: wall, corners: [1, 0, 1, 1]),
            Patch(origin: [t + bevel, low, step], across: [w - t - bevel, 0, 0], up: [0, tall, 0], material: .concrete, albedo: wall, corners: [0, 1, 1, 1]),
            Patch(origin: [-t - bevel, throatHeight + bevel, step], across: [2 * (t + bevel), 0, 0], up: [0, height - throatHeight - bevel, 0], material: .concrete, albedo: wall, corners: [0, 0, 0, 1]),
        ]
    }()

    /// Beyond the step.
    private static let throatPatches: [Patch] = {
        let t = halfThroat, low = lowerFloor, tall = throatHeight - low
        // A wall of either side from `near` to `far`, `aside` behind the others, in `parts`
        // one over the other, each with a light map of its own.
        func walls(_ near: Float, _ far: Float, aside: Float = 0, corners: SIMD2<Float> = .zero, parts: Int = 1) -> [Patch] {
            let depth = near - far, x = t + aside, part = tall / Float(parts)
            return (0..<parts).flatMap { number -> [Patch] in
                let y = low + Float(number) * part, foot: Float = number == 0 ? 1 : 0, top: Float = number == parts - 1 ? 1 : 0
                return [
                    Patch(origin: [-x, y, near], across: [0, 0, -depth], up: [0, part, 0], material: .concrete, albedo: wall, corners: [corners.x, corners.y, foot, top], bump: -1),
                    Patch(origin: [x, y, far], across: [0, 0, depth], up: [0, part, 0], material: .concrete, albedo: wall, corners: [corners.y, corners.x, foot, top], bump: 1),
                ]
            }
        }
        // The light of a tipped picture ends in a slanting line close by, which shows the
        // steps of a coarse map.
        var patches = walls(step - bevel, slot.upperBound, parts: 3) + walls(slot.lowerBound, lit, parts: 3) + walls(lit, end)
            + walls(slot.upperBound, slot.lowerBound, aside: slotDepth, corners: [1, 1])
        // The far cheek of the slot, the one that is seen, and the edge of the step.
        patches += [
            Patch(origin: [-t - slotDepth, low, slot.lowerBound], across: [slotDepth, 0, 0], up: [0, tall, 0], material: .concrete, albedo: wall, corners: [1, 0, 1, 1]),
            Patch(origin: [t, low, slot.lowerBound], across: [slotDepth, 0, 0], up: [0, tall, 0], material: .concrete, albedo: wall, corners: [0, 1, 1, 1]),
            Patch(origin: [-t - bevel, low, step], across: [bevel, 0, -bevel], up: [0, tall + bevel, 0], material: .concrete, albedo: wall, corners: [0, 0, 1, 0]),
            Patch(origin: [t, low, step - bevel], across: [bevel, 0, bevel], up: [0, tall + bevel, 0], material: .concrete, albedo: wall, corners: [0, 0, 1, 0]),
            Patch(origin: [-t, throatHeight, step - bevel], across: [2 * t, 0, 0], up: [0, bevel, bevel], material: .concrete, albedo: wall),
        ]
        for (near, far) in [(step, lit), (lit, end)] {
            let depth = near - far, wide = t + bevel
            // The ceiling begins behind the edge that is taken off.
            let edge = near == step ? step - bevel : near
            patches += [
                Patch(origin: [-wide, low, near], across: [2 * wide, 0, 0], up: [0, 0, -depth], material: .polishedStone, albedo: floor, corners: [1, 1, 0, 0]),
                Patch(origin: [-wide, throatHeight, far], across: [2 * wide, 0, 0], up: [0, 0, edge - far], material: .concrete, albedo: ceiling, corners: [1, 1, 0, 0]),
            ]
        }
        return patches
    }()
}
