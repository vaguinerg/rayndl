#include <metal_stdlib>
using namespace metal;
struct FSIn {
    float4 pos [[position]];
    float4 color;
    float2 uv;
    float2 local;
    float4 params;
};
fragment float4 main0(FSIn in [[stage_in]],
                      texture2d<float> uTex [[texture(0)]],
                      sampler uSampler [[sampler(0)]]) {
    int kind = int(in.params.x + 0.5);
    if (kind == 1) return in.color * uTex.sample(uSampler, in.uv);
    if (kind == 2) return float4(in.color.rgb,
        in.color.a * uTex.sample(uSampler, in.uv).r);
    if (kind == 0) return in.color;
    float aspect = max(in.params.w, 0.001);
    float2 p = float2((in.local.x - 0.5) * aspect, in.local.y - 0.5);
    float d;
    if (kind == 3) {
        d = length(p) - 0.5;
    } else if (kind == 4) {
        float r = length(p);
        d = max(r - 0.5, in.params.y * 0.5 - r);
    } else {
        float2 halfSize = float2(0.5 * aspect, 0.5);
        float rad = clamp(in.params.y, 0.0, 0.5);
        float2 q = abs(p) - (halfSize - rad);
        d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad;
    }
    float aa = max(fwidth(d), 0.001);
    float alpha = 1.0 - smoothstep(-aa, aa, d);
    return float4(in.color.rgb, in.color.a * alpha);
}
