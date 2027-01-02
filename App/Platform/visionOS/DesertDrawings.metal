#include "PictureLight.h"

// What the surfaces of `Desert` are made of. Each is drawn in two steps: first how high
// every point lies, in centimeters, and how light it is; then `drawDesertRelief` turns
// the heights into slopes and darkens what lies deep. All repeat.

// Smooth noise around 0, within about 1, without the blots of `noise`.
static float ripple(float2 at, int period, uint seed) {
    float2 p = at * period;
    int2 c = int2(floor(p));
    float2 f = fract(p), s = f * f * f * (f * (f * 6 - 15) + 10);
    float corners[4];
    for (int k = 0; k < 4; ++k) {
        int2 o = int2(k & 1, k >> 1);
        float turn = hash(c + o, period, seed) * 2 * M_PI_F;
        corners[k] = dot(float2(cos(turn), sin(turn)), f - float2(o));
    }
    return mix(mix(corners[0], corners[1], s.x), mix(corners[2], corners[3], s.x), s.y) * 1.5;
}

static float ripples(float2 at, int period, int octaves, float gain, uint seed) {
    float sum = 0, weight = 1;
    for (int octave = 0; octave < octaves; ++octave, weight *= gain) {
        sum += ripple(at, period, seed + octave) * weight;
        // Finer by the root of 5 and turned, which still repeats: with all of them along
        // the same lines a weave would show.
        at = fract(float2(2 * at.x - at.y, at.x + 2 * at.y));
    }
    return sum;
}

struct Plate {
    float edge;      // how far it is to the crack around it, in cells
    float2 middle;   // the way to its middle, in cells
    float number;    // its own, 0 to 1
};

static float2 plateMiddle(int2 cell, int period, uint seed) {
    return float2(hash(cell, period, seed), hash(cell, period, seed + 1)) * 0.8 + 0.1;
}

static Plate plate(float2 at, int period, uint seed) {
    float2 p = at * period;
    int2 c = int2(floor(p));
    float2 f = fract(p), nearest = 0;
    int2 owner = 0;
    float least = 8;
    for (int j = -1; j <= 1; ++j) {
        for (int i = -1; i <= 1; ++i) {
            float2 to = float2(i, j) + plateMiddle(c + int2(i, j), period, seed) - f;
            if (dot(to, to) < least) { least = dot(to, to); nearest = to; owner = int2(i, j); }
        }
    }
    float edge = 8;
    for (int j = -2; j <= 2; ++j) {
        for (int i = -2; i <= 2; ++i) {
            int2 other = owner + int2(i, j);
            float2 to = float2(other) + plateMiddle(c + other, period, seed) - f;
            if (distance_squared(to, nearest) > 1e-5) { edge = min(edge, dot(0.5 * (nearest + to), normalize(to - nearest))); }
        }
    }
    return { edge, nearest, hash(c + owner, period, seed + 2) };
}

struct Grains {
    float height;  // in cells
    float tone;    // around 0, within 1; 0 between them
};

// Loose stones, at most one to a cell; `share` of the cells have one.
static Grains grains(float2 at, int period, float share, float least, float most, uint seed) {
    float2 p = at * period;
    int2 c = int2(floor(p));
    float2 f = fract(p);
    Grains result = { 0, 0 };
    for (int j = -1; j <= 1; ++j) {
        for (int i = -1; i <= 1; ++i) {
            int2 cell = c + int2(i, j);
            if (hash(cell, period, seed) > share) { continue; }
            float2 away = float2(i, j) + float2(hash(cell, period, seed + 1), hash(cell, period, seed + 2)) - f;
            // Longer one way than the other, and not round.
            float turn = hash(cell, period, seed + 3) * M_PI_F, size = hash(cell, period, seed + 4);
            float2 lain = float2(cos(turn) * away.x + sin(turn) * away.y, (cos(turn) * away.y - sin(turn) * away.x) * (1 + 0.6 * hash(cell, period, seed + 6)));
            // Broken, each along lines of its own.
            lain += 0.22 * abs(lain.yx) * (hash(cell, period, seed + 7) * 2 - 1);
            float radius = mix(least, most, size * size * size);
            float reach = mix(length(lain), max(abs(lain.x), abs(lain.y)), 0.45);
            float up = radius * radius - reach * reach;
            if (up > 0 && sqrt(up) * 0.6 > result.height) {
                result = { sqrt(up) * 0.6, hash(cell, period, seed + 5) * 2 - 1 };
            }
        }
    }
    return result;
}

// Dried mud, 6 m each way.
static float2 mud(float2 at) {
    constexpr float span = 600;
    // The cracks bend a little at every scale, as what breaks does, without waving.
    float2 bend = float2(ripples(at, 9, 6, 0.465, 301), ripples(at, 9, 6, 0.465, 311)) * 0.0130;
    Plate large = plate(at + bend, 14, 11), small = plate(at + bend * 0.8, 40, 17);
    float toLarge = large.edge / 14 * span, toSmall = small.edge / 40 * span;
    // In some places it broke through, in others hardly.
    float strong = smoothstep(-0.30, 0.22, ripples(at, 5, 3, 0.5, 331));
    float fine = smoothstep(0.0, 0.45, ripples(at, 7, 3, 0.5, 341));
    float opening = 0.5 + 0.5 * ripple(at, 19, 351);
    float width = 0.20 + 0.55 * opening * opening * strong;
    // Crumbled: more where it is wide, or a narrow one would fall into dashes.
    float crumbs = ripples(at, 150, 4, 0.62, 321);
    toLarge += crumbs * width * 0.27;
    toSmall += crumbs * 0.05;
    float cut = strong * (1 - smoothstep(width * 0.35, width * 1.5, toLarge));
    float hair = fine * (1 - smoothstep(0.05, 0.36, toSmall));
    // How far the rims are worn, which is not the same all along.
    float worn = 0.5 + 0.5 * ripple(at, 37, 353);

    float height = 0.9 * ripples(at, 7, 3, 0.5, 361);
    // Each plate settled at a slant of its own, its rim a little up and worn round.
    float turn = large.number * 2 * M_PI_F * 7;
    height += strong * 0.016 * dot(float2(cos(turn), sin(turn)), large.middle / 14 * span);
    height += strong * (0.16 * exp(-max(toLarge, 0.0) / 5.0) - (0.03 + 0.20 * worn * worn) * exp(-max(toLarge, 0.0) / (0.6 + 1.4 * worn)));
    height += fine * (0.04 * exp(-max(toSmall, 0.0) / 2.0) - 0.07 * exp(-max(toSmall, 0.0) / 0.6));
    height -= 0.75 * cut + 0.20 * hair;
    // The skin of the mud: lumps, blisters and pits.
    float skin = ripples(at, 52, 5, 0.48, 371);
    // Smooth in some places and rough in others.
    float rough = smoothstep(-0.35, 0.45, ripples(at, 6, 4, 0.55, 373));
    height += (0.10 + 0.14 * rough) * skin * (1 - 0.7 * cut);
    height -= 0.10 * smoothstep(0.42, 0.75, ripple(at, 330, 381)) * smoothstep(-0.1, 0.4, ripple(at, 23, 383));
    // Loose stones, gathered here and there and in the cracks.
    float gathered = smoothstep(0.05, 0.6, ripples(at, 9, 3, 0.5, 391));
    Grains loose = grains(at, 210, 0.10 + 0.45 * gathered, 0.05, 0.40, 401);
    height += loose.height * span / 210;

    // Stains and drifted dust, with edges here and there.
    float stains = ripples(at + bend * 2, 12, 6, 0.58, 411);
    float tone = 1 + 0.13 * stains + 0.10 * smoothstep(0.10, 0.28, stains) - 0.08 * rough
        + 0.09 * (large.number - 0.5) * strong + 0.10 * ripples(at, 70, 5, 0.62, 421) + 0.07 * skin;
    tone *= 1 - 0.55 * cut - 0.30 * hair;
    if (loose.height > 0) { tone = 0.90 + 0.20 * loose.tone; }
    return float2(height, tone);
}

// What is seen of it from close by, 80 cm each way: sand and dust.
static float2 dust(float2 at) {
    constexpr float span = 80;
    Grains sand = grains(at, 260, 0.55, 0.16, 0.42, 431), coarse = grains(at, 90, 0.10, 0.08, 0.24, 441);
    float height = 0.10 * ripples(at, 22, 4, 0.50, 451) + sand.height * span / 260 * 0.7 + coarse.height * span / 90;
    height -= 0.04 * smoothstep(0.45, 0.8, ripple(at, 95, 461));
    float tone = 1 + 0.06 * ripples(at, 13, 5, 0.6, 471) + 0.12 * sand.tone * step(1e-4, sand.height);
    if (coarse.height > 0) { tone = 0.95 + 0.22 * coarse.tone; }
    return float2(height, tone);
}

// Weathered, broken stone, 60 cm each way.
static float2 stone(float2 at) {
    float2 bent = at + float2(ripple(at, 5, 481), ripple(at, 5, 482)) * 0.03;
    // Sharp where it broke, and rough all over.
    float edged = 0, weight = 1;
    for (int octave = 0, period = 6; octave < 6; ++octave, period *= 2, weight *= 0.52) {
        edged += (0.35 - abs(ripple(bent, period, 491 + octave))) * weight;
    }
    float rough = ripples(at, 40, 4, 0.58, 501);
    float pits = smoothstep(0.40, 0.75, ripple(at, 75, 511)) * smoothstep(-0.2, 0.4, ripple(at, 9, 513));
    float height = 1.5 * edged + 0.22 * rough - 0.22 * pits;
    float tone = 1 + 0.16 * ripples(at, 5, 5, 0.6, 521) + 0.10 * rough + 0.14 * (hash(int2(at * 512), 512, 531) - 0.5) - 0.12 * pits;
    return float2(height, tone);
}

constant float spans[] = { 600, 80, 60 };

// Red: the height; green: how light it is. `kind`: mud, dust or stone.
kernel void drawDesertHeights(texture2d<float, access::write> map [[texture(0)]],
                              constant uint &kind [[buffer(0)]],
                              uint2 id [[thread_position_in_grid]]) {
    float2 at = (float2(id) + 0.5) / map.get_width(), drawn;
    switch (kind) {
        case 0: drawn = mud(at); break;
        case 1: drawn = dust(at); break;
        default: drawn = stone(at); break;
    }
    map.write(float4(drawn, 0, 1), id);
}

// Red: how light it is, 0.7 for 1; green and blue: how it rises along the texture's x and
// y, 0.5 where it is level and 1 for a slope of 1.
kernel void drawDesertRelief(texture2d<float, access::write> map [[texture(0)]],
                             texture2d<float> heights [[texture(1)]],
                             constant uint &kind [[buffer(0)]],
                             uint2 id [[thread_position_in_grid]]) {
    uint size = map.get_width();
    float texel = spans[kind] / size;
    auto height = [&](int2 step) { return heights.read(uint2(int2(id) + step + int(size)) % size).x; };
    float2 here = heights.read(id).xy;
    float2 rise = float2(height(int2(1, 0)) - height(int2(-1, 0)), height(int2(0, 1)) - height(int2(0, -1))) / (2 * texel);
    // Less light gets to what its surroundings stand above.
    float deep = 0;
    for (int ring = 1; ring <= 3; ++ring) {
        int reach = ring * ring * 2;
        float around = 0;
        for (int k = 0; k < 8; ++k) {
            float turn = (k + 0.5 * (ring & 1)) * M_PI_F / 4;
            around += height(int2(round(float2(cos(turn), sin(turn)) * reach)));
        }
        deep += max((around / 8 - here.x) / (reach * texel), 0.0);
    }
    float tone = here.y / (1 + 0.9 * deep);
    // Down there the opposite side keeps the light off the slope that faces it.
    rise /= 1 + 1.6 * deep;
    map.write(float4(clamp(tone * 0.7, 0.0, 1.0), clamp(rise / 2 + 0.5, 0.0, 1.0), 1), id);
}

// Broad patches: salt where the last water stood, and drifts of dust.
kernel void drawDesertPatches(texture2d<float, access::write> map [[texture(0)]],
                              uint2 id [[thread_position_in_grid]]) {
    float2 at = (float2(id) + 0.5) / map.get_width();
    float2 bent = at + float2(ripples(at, 6, 4, 0.5, 541), ripples(at, 6, 4, 0.5, 551)) * 0.03;
    float salt = ripples(bent, 6, 7, 0.56, 561), drift = ripples(bent, 14, 6, 0.53, 571);
    float value = 1 + 0.17 * smoothstep(-0.05, 0.40, salt) - 0.14 * smoothstep(0.05, 0.5, -salt) + 0.07 * drift;
    map.write(float4(clamp(value * 0.7, 0.0, 1.0), 0, 0, 1), id);
}

constant float3 nightTint = float3(0.92, 0.99, 1.13);

// The whole sky as a round map: straight up in the middle, 100° from it at the edge.
kernel void drawDesertSky(texture2d<float, access::write> map [[texture(0)]],
                          uint2 id [[thread_position_in_grid]]) {
    float2 from = ((float2(id) + 0.5) / map.get_width() - 0.5) * 2;
    float up = max(90 - length(from) * 100, 0.0);
    // Most of the change is close to the horizon; one side is a little lighter.
    float turn = atan2(from.x, -from.y);
    float side = 1 + 0.22 * cos(turn + 0.7) + 0.08 * cos(2 * turn - 1.1);
    float light = 0.00035 + (0.0031 * exp(-up / 5.5) + 0.0011 * exp(-up / 20)) * side;
    map.write(float4(light * nightTint, 1), id);
}

// The hills from the horizon up, which haze makes lighter at the foot; `kind` is the
// ridge, the farthest first.
kernel void drawDesertRidge(texture2d<float, access::write> map [[texture(0)]],
                            constant uint &kind [[buffer(0)]],
                            uint2 id [[thread_position_in_grid]]) {
    float up = (float(id.y) + 0.5) / map.get_height() * 7;
    float2 tones[] = { float2(0.0019, 0.0024), float2(0.0011, 0.0020), float2(0.0006, 0.0016) };
    // Gullies, which run down and are hardly seen for haze.
    float2 at = (float2(id) + 0.5) / float2(map.get_width(), map.get_height());
    float2 along = float2(at.x + 0.004 * ripple(at, 40, 581), at.y * 0.10);
    float gullies = 0, weight = 1;
    for (int octave = 0, period = 90; octave < 3; ++octave, period *= 2, weight *= 0.6) {
        gullies += ripple(along, period, 591 + octave) * weight;
    }
    float tone = tones[kind].x * (1 + 0.38 * gullies * (0.4 + 0.3 * float(kind)));
    map.write(float4(mix(tone, tones[kind].y, exp(-up / 0.6)) * nightTint, 1), id);
}

// Even noise that hides the steps of the dark gradients.
kernel void drawGrain(texture2d<float, access::write> map [[texture(0)]],
                      uint2 id [[thread_position_in_grid]]) {
    int size = map.get_width();
    float value = (hash(int2(id), size, 231) + hash(int2(id), size, 233)) / 2;
    map.write(float4(value, value, value, 1), id);
}

// Soft dots side by side, the brightest first.
kernel void drawDesertStars(texture2d<float, access::write> map [[texture(0)]],
                            uint2 id [[thread_position_in_grid]]) {
    uint side = map.get_height(), kind = id.x / side;
    float2 from = (float2(id.x % side, id.y) + 0.5) / side * 2 - 1;
    float away = length(from) * 3.4;
    float value = 0.10 * pow(0.70, float(kind)) * exp(-away * away / 2) * (1 - smoothstep(0.85, 0.97, length(from)));
    map.write(float4(value, value, value, 1), id);
}
