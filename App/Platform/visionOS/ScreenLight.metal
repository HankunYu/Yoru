#include <metal_stdlib>
using namespace metal;

// The input is linear after hardware sRGB decoding, or already linear FP16. Places on the
// picture run from the top left of the visible eye, 0 to 1. `crop` takes them to the
// texture, `insets` are the black bars in the file: left, top, right, bottom. `gain` is
// what the material shows the values times.

static float2 place(float2 uv, constant float4 &crop, float2 halfTexel) {
    // Clamp to the outermost texel center inside this eye, including SBS/TB seams.
    return clamp(crop.zw + uv * crop.xy, crop.zw + halfTexel, crop.zw + crop.xy - halfTexel);
}

// One color for each place along the top, bottom, left and right edge, in rows. The hue is
// that of the single pixel at the edge, so that neighbors do not blend. How bright it is
// comes from the mean of the surroundings, so that a single dot or noise does not decide.
kernel void sampleScreenEdges(texture2d<float> frame [[texture(0)]],
                              constant float4 &crop [[buffer(0)]],
                              device float4 *colors [[buffer(1)]],
                              constant float4 &insets [[buffer(2)]],
                              constant float &gain [[buffer(3)]],
                              uint2 id [[thread_position_in_grid]],
                              uint2 grid [[threads_per_grid]]) {
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    float2 halfTexel = 0.5 / float2(frame.get_width(), frame.get_height());
    float2 low = insets.xy, high = 1 - insets.zw;

    bool isHorizontal = id.y < 2;
    float along = float(id.x) / grid.x;
    float across = (id.y & 1) ? 1.0 : 0.0;
    float2 edge = clamp(isHorizontal ? float2(along, across) : float2(across, along), low, high);
    float2 tangent = isHorizontal ? float2(1, 0) : float2(0, 1);
    float2 inward = (isHorizontal ? float2(0, 1) : float2(1, 0)) * (across > 0 ? -1.0 : 1.0);

    // A tenth of the edge wide and a tenth of the picture deep.
    float3 mean = 0;
    float brightness = 0;
    for (int j = 0; j < 8; ++j) {
        for (int i = 0; i < 12; ++i) {
            float2 uv = edge + tangent * (((i + 0.5) / 12 - 0.5) * 0.1) + inward * ((j + 0.5) / 8 * 0.1);
            float3 rgb = max(frame.sample(smooth, place(clamp(uv, low, high), crop, halfTexel), level(0)).rgb * gain, 0.0);
            float peak = max3(rgb.r, rgb.g, rgb.b);
            float limited = min(peak, 1.0);
            mean += rgb * (limited / max(peak, 1e-6));
            brightness += limited;
        }
    }
    mean /= 96;
    brightness /= 96;

    float3 pixel = max(frame.sample(nearest, place(edge, crop, halfTexel), level(0)).rgb * gain, 0.0);
    float pixelPeak = max3(pixel.r, pixel.g, pixel.b);
    float meanPeak = max3(mean.r, mean.g, mean.b);
    // A pixel far darker than what is around it has no hue worth showing.
    float trust = smoothstep(0.02, 0.10, pixelPeak / max(brightness, 1e-6));
    float3 hue = mix(mean / max(meanPeak, 1e-6), pixel / max(pixelPeak, 1e-6), trust);
    hue /= max(max3(hue.r, hue.g, hue.b), 1e-6);
    colors[id.y * grid.x + id.x] = float4(hue * brightness, 1);
}

// How deep the black is on lines going in from the top, bottom, left and right, in rows.
// -1 for a line with nothing but black.
kernel void findBlackBars(texture2d<float> frame [[texture(0)]],
                          constant float4 &crop [[buffer(0)]],
                          device float *depths [[buffer(1)]],
                          constant float &gain [[buffer(3)]],
                          uint2 id [[thread_position_in_grid]],
                          uint2 grid [[threads_per_grid]]) {
    constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
    // Lines from above and below keep clear of the middle, where subtitles stand in the bars.
    constexpr float columns[4] = { 0.08, 0.2, 0.8, 0.92 };
    constexpr float rows[4] = { 0.2, 0.4, 0.6, 0.8 };
    // Five percent of the encoded signal.
    constexpr float black = 0.004;

    float2 size = float2(frame.get_width(), frame.get_height());
    bool isHorizontal = id.y < 2;
    int total = max(1, int(isHorizontal ? size.y * crop.y : size.x * crop.x));
    float line = isHorizontal ? columns[id.x] : rows[id.x];
    float depth = -1;
    for (int i = 0; i < total * 45 / 100; ++i) {
        float across = (i + 0.5) / total;
        if (id.y & 1) { across = 1 - across; }
        float2 uv = isHorizontal ? float2(line, across) : float2(across, line);
        float3 rgb = frame.sample(nearest, place(uv, crop, 0.5 / size), level(0)).rgb * gain;
        if (max3(rgb.r, rgb.g, rgb.b) > black) {
            depth = float(i) / total;
            break;
        }
    }
    depths[id.y * grid.x + id.x] = depth;
}
