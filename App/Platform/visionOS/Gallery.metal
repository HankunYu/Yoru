#include "PictureLight.h"

// The light in the hall of `Gallery`, and what its surfaces are made of.

struct GalleryPatch {
    float4 origin;  // w: albedo
    float4 across;
    float4 up;
    float4 normal;
    float4 corners;
};

struct GalleryScene {
    PictureScreen screen;
    float4 step;    // half the width beyond the step, where it is; the curb, its height
    float base;     // what is seen of the hall with a black picture
    float visible;  // 1, or less while the hall comes
    float throat;   // how high it is beyond the step
};

// One cell of the light map for each patch, four to a row. Cells without one are left out.
kernel void lightGallery(texture2d<float, access::write> map [[texture(0)]],
                         constant GalleryPatch *patches [[buffer(0)]],
                         constant GalleryScene &scene [[buffer(1)]],
                         constant float4 *colors [[buffer(2)]],
                         constant uint &count [[buffer(3)]],
                         uint2 id [[thread_position_in_grid]]) {
    uint cell = map.get_width() / 4;
    uint number = id.y / cell * 4 + id.x / cell;
    if (number >= count) { return; }
    constant GalleryPatch &patch = patches[number];
    // The outermost texels lie on the edges, so that the filter never leaves the cell.
    float2 at = float2(id % cell) / (cell - 1);
    float3 place = patch.origin.xyz + patch.across.xyz * at.x + patch.up.xyz * at.y;
    float3 normal = patch.normal.xyz;

    float area = scene.screen.tileArea();
    float3 light = 0, mean = 0;
    for (uint y = 0; y < tiles.y; ++y) {
        for (uint x = 0; x < tiles.x; ++x) {
            float3 color = colors[y * tiles.x + x].rgb;
            mean += color;
            float3 lamp = scene.screen.lamp(uint2(x, y));
            // The blocks of the step stand in the way of what is not between them, and the
            // wall over the way through of what is higher.
            float open = 1;
            if (place.z > scene.step.y - 0.001 && lamp.z < scene.step.y) {
                float2 way = mix(place.xy, lamp.xy, (scene.step.y - place.z) / (lamp.z - place.z));
                // As soft as a tile is wide, or its edges would show in the shadow.
                if (abs(place.x) > scene.step.x + 0.03) {
                    open = 1 - smoothstep(scene.step.x - 0.12, scene.step.x + 0.12, abs(way.x));
                }
                if (place.y > scene.throat + 0.03) {
                    open *= 1 - smoothstep(scene.throat - 0.12, scene.throat + 0.12, way.y);
                }
            }
            // And the platform with its curb, of what is low.
            // Right at its foot too, where the way begins at the curb itself. A picture that
            // has come over the platform shines down on it past the curb.
            if (lamp.z < scene.step.z - 0.01 && place.z > scene.step.z + (place.y < scene.step.w / 2 ? -0.001 : 0.001)) {
                float height = place.y + (lamp.y - place.y) * (scene.step.z - place.z) / (lamp.z - place.z);
                open *= smoothstep(-0.05, 0.05, height - scene.step.w);
            }
            light += color * (open * scene.screen.reach(lamp, area, place, normal));
        }
    }
    mean /= tiles.x * tiles.y;

    // Less light gets into the corners.
    float2 size = float2(length(patch.across.xyz), length(patch.up.xyz));
    float4 edges = float4(at.x * size.x, (1 - at.x) * size.x, at.y * size.y, (1 - at.y) * size.y);
    float4 shade = 1 - 0.45 * patch.corners * exp(-edges / 0.9);
    float open = shade.x * shade.y * shade.z * shade.w;
    // What the hall throws back at itself, and its end lost in the dark.
    float depth = 1 - smoothstep(8.0, 34.0, -place.z);
    light = (light + mean * 0.008 * depth) * patch.origin.w / M_PI_F;
    float base = scene.base * patch.origin.w / 0.16 * depth;
    // Unevenness larger than the drawings, which would be seen to repeat without it.
    float3 spread = place / 24 + 0.5;
    float uneven = noise(spread.xy + spread.z, 9, 71) + 0.6 * noise(spread.zy + spread.x * 0.7, 17, 73) - 0.8;
    map.write(float4((light + base) * open * (1 + 0.28 * uneven) * scene.visible, 1), id);
}

// What the surfaces are made of. Red is how light a place is, about 0.7 on average; green
// how the surface rises along the texture's x, 0.5 where it is level. All repeat.

// The way to the middle of the nearest hole the ties of the forms leave: four in a panel.
static float2 toHole(float2 meters) {
    float2 cell = float2(1.2, 0.6);
    return (fract(meters / cell) - 0.5) * cell;
}

// In meters, outwards. The swell of the panels is more than there would be, or it could
// not be seen.
static float concreteHeight(float2 at) {
    float2 meters = at * 4.8;
    float hole = -0.006 * (1 - smoothstep(0.009, 0.015, length(toHole(meters))));
    float2 panel = meters / float2(2.4, 1.2);
    float2 inside = min(fract(panel), 1 - fract(panel)) * float2(2.4, 1.2);
    float joint = -0.003 * (1 - smoothstep(0.002, 0.006, min(inside.x, inside.y)));
    return hole + joint + 0.035 * clouds(at, 9, 91);
}

// Cast concrete, 4.8 m each way: panels of 2.4 by 1.2 m.
static float2 concrete(float2 at, float texel) {
    float2 meters = at * 4.8;
    float2 panel = meters / float2(2.4, 1.2);
    float value = 1 + clouds(at, 5, 7) * 0.40 + (hash(int2(floor(panel)), 64, 3) - 0.5) * 0.07;
    // Where water ran down, and the layers it was poured in.
    float streaks = noise(float2(at.x, at.y * 0.0625), 96, 41) * noise(at, 7, 43);
    value *= 1 - 0.10 * smoothstep(0.25, 0.80, streaks);
    float layer = meters.y / 0.6 + (noise(at, 8, 47) - 0.5) * 0.5;
    value *= 1 - 0.05 * smoothstep(0.42, 0.5, abs(fract(layer) - 0.5)) * noise(at, 24, 53);
    value += (noise(at, 512, 31) + noise(at, 1024, 37) - 1) * 0.06;
    // Small pores.
    float pore = noise(at, 700, 59) * noise(at, 60, 61);
    value *= 1 - 0.25 * smoothstep(0.72, 0.85, pore);

    float2 inside = min(fract(panel), 1 - fract(panel)) * float2(2.4, 1.2);
    float joint = min(inside.x, inside.y);
    value *= mix(0.66, 1.0, smoothstep(0.002, 0.007, joint));
    value *= 1 - 0.06 * exp(-joint / 0.05);
    // Shallow, not black: a hole is as light as its depth lets it be.
    float hole = length(toHole(meters));
    value *= mix(0.74, 1.0, smoothstep(0.010, 0.016, hole));
    value *= 1 - 0.05 * exp(-max(hole - 0.015, 0.0) / 0.03);

    float rise = (concreteHeight(at + float2(texel, 0)) - concreteHeight(at - float2(texel, 0))) / (2 * texel * 4.8);
    return float2(value * 0.7, 0.5 + clamp(rise * 0.7, -0.5, 0.5));
}

// Slabs of 2.4 m, ground smooth: even, with fine grains and a few faint veins.
static float polishedStone(float2 at) {
    float2 slab = at * 2;
    float value = 1 + clouds(at, 6, 11) * 0.22 + (hash(int2(floor(slab)), 64, 5) - 0.5) * 0.08;
    float vein = abs(noise(at + clouds(at, 8, 17) * 0.12, 5, 19) - 0.5);
    value *= 1 + 0.10 * (1 - smoothstep(0.0, 0.02, vein));
    value += (noise(at, 512, 23) - 0.5) * 0.10;
    float2 inside = min(fract(slab), 1 - fract(slab)) * 2.4;
    value *= mix(0.78, 1.0, smoothstep(0.002, 0.007, min(inside.x, inside.y)));
    return value * 0.7;
}

// 2.4 m each way of coarse, split stone, without joints.
static float matteStone(float2 at) {
    float value = 1 + clouds(at, 10, 13) * 0.45;
    value += (noise(at, 256, 27) - 0.5) * 0.22 + (noise(at, 512, 29) - 0.5) * 0.16;
    return value * 0.7;
}

kernel void drawMaterial(texture2d<float, access::write> map [[texture(0)]],
                         constant uint &kind [[buffer(0)]],
                         uint2 id [[thread_position_in_grid]]) {
    float texel = 1.0 / map.get_width();
    float2 at = (float2(id) + 0.5) * texel;
    float2 drawn = float2(0, 0.5);
    switch (kind) {
        case 0: drawn = concrete(at, texel); break;
        case 1: drawn.x = polishedStone(at); break;
        default: drawn.x = matteStone(at); break;
    }
    map.write(float4(clamp(drawn, 0.0, 1.0), 0, 1), id);
}
