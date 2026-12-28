#include <metal_stdlib>
using namespace metal;

struct Vertex {
    packed_float3 position;
    packed_float2 coordinate;
};

struct Uniforms {
    float4x4 transform;
    // Picks one eye's part of the frame; coordinates run from the bottom left.
    float2 scale;
    float2 offset;
    float gain;
};

struct Varyings {
    float4 position [[position]];
    float2 coordinate;
};

vertex Varyings surfaceVertex(uint id [[vertex_id]], const device Vertex *vertices [[buffer(0)]],
                              constant Uniforms &uniforms [[buffer(1)]]) {
    Varyings out;
    out.position = uniforms.transform * float4(float3(vertices[id].position), 1);
    float2 eye = float2(vertices[id].coordinate) * uniforms.scale + uniforms.offset;
    // A texture's rows run down from the top.
    out.coordinate = float2(eye.x, 1 - eye.y);
    return out;
}

fragment float4 surfaceFragment(Varyings in [[stage_in]], constant Uniforms &uniforms [[buffer(1)]],
                                texture2d<float> frame [[texture(0)]], sampler frameSampler [[sampler(0)]]) {
    return float4(frame.sample(frameSampler, in.coordinate).rgb * uniforms.gain, 1);
}
