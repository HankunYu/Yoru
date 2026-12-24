#include <metal_stdlib>
using namespace metal;

struct PatternUniforms {
    float time;
    int layout;      // 0 mono, 1 side by side, 2 over-under
    int pattern;     // 0 eyes and grid, 1 gray ramp, 2 luminance blocks
    float2 grid;     // grid cells across and down one eye's picture
};

struct VertexOut {
    float4 position [[position]];
    float2 uv;       // origin at the top left
};

vertex VertexOut probeVertex(uint vertexID [[vertex_id]]) {
    // One triangle covering the target.
    float2 corners[3] = { float2(-1, -1), float2(3, -1), float2(-1, 3) };
    VertexOut out;
    out.position = float4(corners[vertexID], 0, 1);
    out.uv = float2(corners[vertexID].x * 0.5 + 0.5, 0.5 - corners[vertexID].y * 0.5);
    return out;
}

static float3 eyesAndGrid(float2 e, int eye, bool stereo, PatternUniforms u) {
    float3 color = !stereo ? float3(0.12) : (eye == 0 ? float3(0.30, 0.05, 0.05) : float3(0.05, 0.05, 0.30));
    // Grid lines; on a sphere they have to come out as meridians and parallels.
    float2 cell = fract(e * u.grid);
    float2 width = u.grid * 0.0015;
    if (cell.x < width.x || cell.y < width.y) color = float3(0.5);
    // Center cross.
    float2 c = abs(e - 0.5);
    if ((c.x < 0.002 && c.y < 0.05) || (c.y < 0.002 && c.x < 0.05)) color = float3(1);
    // "Up" marker at the top.
    if (e.y < 0.04 && c.x < 0.03) color = float3(1, 0.8, 0);
    // Which eye: a disc for the left, a square for the right.
    float2 mark = e - float2(0.5, 0.3);
    if (stereo && eye == 0 && length(mark * float2(u.grid.x / u.grid.y, 1)) < 0.04) color = float3(1, 0.2, 0.2);
    if (stereo && eye == 1 && max(abs(mark.x) * u.grid.x / u.grid.y, abs(mark.y)) < 0.04) color = float3(0.3, 0.4, 1);
    // A bar that crosses once every four seconds, to see frames arriving.
    if (abs(e.x - fract(u.time * 0.25)) < 0.002) color = float3(1);
    return color;
}

static float3 grayRamp(float2 e) {
    // Top: sixteen steps even in sRGB encoding. Bottom: the same, continuous.
    float encoded = e.y < 0.5 ? floor(e.x * 16) / 15 : e.x;
    return float3(pow(clamp(encoded, 0.0, 1.0), 2.2));
}

static float3 luminanceBlocks(float2 e) {
    // Linear values; above 1 only a target that keeps them can show a difference.
    float levels[6] = { 0.0, 0.18, 1.0, 2.0, 4.0, 8.0 };
    int index = clamp(int(e.x * 6), 0, 5);
    float value = levels[index];
    // A strip of reference white under the blocks.
    if (e.y > 0.8) value = 1.0;
    return float3(value);
}

fragment float4 probeFragment(VertexOut in [[stage_in]], constant PatternUniforms &u [[buffer(0)]]) {
    float2 e = in.uv;
    int eye = 0;
    if (u.layout == 1) { eye = e.x < 0.5 ? 0 : 1; e.x = fract(e.x * 2); }
    if (u.layout == 2) { eye = e.y < 0.5 ? 0 : 1; e.y = fract(e.y * 2); }
    float3 color;
    if (u.pattern == 1) color = grayRamp(e);
    else if (u.pattern == 2) color = luminanceBlocks(e);
    else color = eyesAndGrid(e, eye, u.layout != 0, u);
    // Linear values: an sRGB target encodes them on write, a float target keeps them.
    return float4(color, 1);
}
