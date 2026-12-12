#include <metal_stdlib>
using namespace metal;
struct FSIn {
    float4 pos [[position]];
    float4 color;
    float2 uv;
};
fragment float4 main0(FSIn in [[stage_in]],
                      texture2d<float> uTex [[texture(0)]],
                      sampler uSampler [[sampler(0)]]) {
    return in.color * uTex.sample(uSampler, in.uv);
}
