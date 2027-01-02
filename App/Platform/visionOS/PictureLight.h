#pragma once
#include <metal_stdlib>
using namespace metal;

// What the kernels of the sceneries share: the picture taken for a lamp of a few colored
// tiles, and noise. White is 1.

// As in PictureTiles.
constant uint2 tiles = uint2(12, 7);

/// As in `ScreenData`.
struct PictureScreen {
    float4 center;
    float4 right;   // half the picture's width, as a vector
    float4 up;      // half its height
    float4 normal;

    float tileArea() const constant { return 4 * length(right.xyz) * length(up.xyz) / (tiles.x * tiles.y); }

    /// The middle of a tile.
    float3 lamp(uint2 tile) const constant {
        float2 offset = (float2(tile) + 0.5) / float2(tiles) * 2 - 1;
        return center.xyz + right.xyz * offset.x - up.xyz * offset.y;
    }

    /// What a place gets of a tile, as of any flat lamp: by both slants and the distance.
    /// The first three say where from, and how much a surface facing there would get.
    float4 gather(float3 lamp, float area, float3 place, float3 facing) const constant {
        // Close by a tile is no point: taken for one, each makes a spot of its own.
        int parts = distance_squared(lamp, place) < 12 * area ? 4 : 1;
        float4 seen = 0;
        for (int part = 0; part < parts * parts; ++part) {
            float2 inside = ((float2(part % parts, part / parts) + 0.5) / parts - 0.5) * 2 / float2(tiles);
            float3 way = lamp + right.xyz * inside.x - up.xyz * inside.y - place;
            float square = max(dot(way, way), 1e-4);
            // Not divided by the distance yet, hence its fourth power.
            seen += float4(way, max(dot(way, facing), 0.0)) * (max(-dot(way, normal.xyz), 0.0) / (square * square));
        }
        return seen * area / (parts * parts);
    }

    float reach(float3 lamp, float area, float3 place, float3 facing) const constant {
        return gather(lamp, area, place, facing).w;
    }
};

// Noise that repeats after `period`.
static inline float hash(int2 cell, int period, uint seed) {
    uint2 c = uint2(((cell % period) + period) % period);
    uint n = c.x * 374761393u + c.y * 668265263u + seed * 2246822519u;
    n = (n ^ (n >> 13)) * 1274126177u;
    return float(n ^ (n >> 16)) / 4294967295.0;
}

static inline float noise(float2 at, int period, uint seed) {
    float2 p = at * period;
    int2 c = int2(floor(p));
    float2 f = fract(p);
    f = f * f * f * (f * (f * 6 - 15) + 10);
    return mix(mix(hash(c, period, seed), hash(c + int2(1, 0), period, seed), f.x),
               mix(hash(c + int2(0, 1), period, seed), hash(c + int2(1, 1), period, seed), f.x), f.y);
}

static inline float clouds(float2 at, int period, uint seed) {
    float sum = 0, weight = 0.5;
    for (int octave = 0; octave < 5; ++octave, period *= 2) {
        sum += (noise(at, period, seed + octave) - 0.5) * weight;
        weight *= 0.55;
    }
    return sum;
}
