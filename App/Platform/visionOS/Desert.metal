#include "PictureLight.h"

// The light on the lake bed of `Desert`.

struct DesertSurfel {
    float4 place;   // w: albedo
    float4 normal;  // w: how open it lies to the sky
};

struct DesertScene {
    PictureScreen screen;
    float4 night;   // the ground near by and far off with a black picture
    uint stones;
    uint stoneTexels;
    float visible;
};

// One texel of the light map for each surfel. `toward` tells how much more light a slope
// along the map's x or y gets there, as a part of the light: what the relief of the
// drawings is lit by.
kernel void lightDesert(texture2d<float, access::write> map [[texture(0)]],
                        texture2d<float, access::write> toward [[texture(1)]],
                        device const DesertSurfel *surfels [[buffer(0)]],
                        constant DesertScene &scene [[buffer(1)]],
                        constant float4 *colors [[buffer(2)]],
                        constant float4 *stones [[buffer(3)]],
                        uint2 id [[thread_position_in_grid]]) {
    DesertSurfel surfel = surfels[id.y * map.get_width() + id.x];
    float3 place = surfel.place.xyz, normal = surfel.normal.xyz;
    float away = length(place.xz);

    float3 light = 0, flow = 0;
    float3 back = place - scene.screen.center.xyz;
    float side = length(scene.screen.right.xyz) + length(scene.screen.up.xyz);
    // Nothing behind the picture is lit, nor what is too far away to tell.
    if (dot(back, scene.screen.normal.xyz) > -side && length_squared(back) < 60 * 60) {
        float area = scene.screen.tileArea();
        for (uint y = 0; y < tiles.y; ++y) {
            for (uint x = 0; x < tiles.x; ++x) {
                float3 color = colors[y * tiles.x + x].rgb;
                float4 reach = scene.screen.gather(scene.screen.lamp(uint2(x, y)), area, place, normal);
                light += color * reach.w;
                flow += reach.xyz * dot(color, float3(0.2126, 0.7152, 0.0722));
            }
        }
        // The stones' shadows, as soft as the picture is large from there.
        float3 way = scene.screen.center.xyz - place;
        float span = length(way);
        way /= span;
        float open = 1;
        for (uint index = 0; index < scene.stones; ++index) {
            float3 to = stones[index].xyz - place;
            float along = dot(to, way), radius = stones[index].w;
            // Not by itself, which its slants tell already.
            if (along <= 0 || dot(to, to) < radius * radius * 1.1 || along > radius * 14) { continue; }
            float blur = along * length(scene.screen.up.xyz) / span;
            float hidden = min(radius * radius / (blur * blur + 1e-5), 1.0);
            open *= 1 - hidden * 0.9 * (1 - smoothstep(max(radius - blur, 0.0) * 0.8, radius + blur, length(to - way * along)));
        }
        light *= open;
        flow *= open;
    }
    float3 night = float3(0.93, 0.99, 1.11) * mix(scene.night.x, scene.night.y, smoothstep(12.0, 260.0, away)) * surfel.place.w / 0.19;
    light = light * surfel.place.w / M_PI_F + night * (0.55 + 0.45 * normal.y);
    map.write(float4(light * surfel.normal.w * scene.visible, 1), id);

    // The way the map runs over the surface here: from this texel to the next, or from the
    // one before at the end of a part.
    uint width = map.get_width();
    bool ground = id.y < width;
    uint part = ground ? width : scene.stoneTexels;
    uint2 inside = ground ? id : uint2(id.x, id.y - width) % part;
    float3 u = (inside.x + 1 < part ? surfels[id.y * width + id.x + 1].place.xyz - place : place - surfels[id.y * width + id.x - 1].place.xyz);
    float3 v = (inside.y + 1 < part ? surfels[(id.y + 1) * width + id.x].place.xyz - place : place - surfels[(id.y - 1) * width + id.x].place.xyz);
    float2 more = -float2(dot(flow, u) / max(length(u), 1e-6), dot(flow, v) / max(length(v), 1e-6));
    more *= surfel.place.w / M_PI_F / max(dot(light, float3(0.2126, 0.7152, 0.0722)), 1e-5);
    toward.write(float4(clamp(more, -4.0, 4.0), 0, 1), id);
}
