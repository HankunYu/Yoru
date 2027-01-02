#include "PictureLight.h"

// The mean color of each tile of the picture. `crop` and `gain` as in ScreenLight.metal.
kernel void readPictureTiles(texture2d<float> frame [[texture(0)]],
                             constant float4 &crop [[buffer(0)]],
                             device float4 *colors [[buffer(1)]],
                             constant float &gain [[buffer(2)]],
                             uint2 id [[thread_position_in_grid]]) {
    constexpr sampler smooth(filter::linear, address::clamp_to_edge);
    constexpr int count = 16;
    float3 sum = 0;
    for (int j = 0; j < count; ++j) {
        for (int i = 0; i < count; ++i) {
            float2 uv = (float2(id) + (float2(i, j) + 0.5) / count) / float2(tiles);
            float3 rgb = max(frame.sample(smooth, crop.zw + uv * crop.xy, level(0)).rgb * gain, 0.0);
            // A highlight counts as white: it is small, and is not to flash up the hall.
            sum += rgb / max(1.0, max3(rgb.r, rgb.g, rgb.b));
        }
    }
    colors[id.y * tiles.x + id.x] = float4(sum / (count * count), 1);
}
