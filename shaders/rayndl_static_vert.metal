#include <metal_stdlib>
using namespace metal;
struct VSIn {
    float4 color [[attribute(1)]];
    float2 uv [[attribute(2)]];
    float4 modelPos [[attribute(4)]];
    float4 normal [[attribute(5)]];
};
struct Uniforms {
    float4x4 mvp;
    float4x4 matModel;
    float4 colDiffuse;
};
struct VSOut {
    float4 pos [[position]];
    float4 color;
    float2 uv;
    float pointSize [[point_size]];
};
vertex VSOut main0(VSIn in [[stage_in]],
                   constant Uniforms &u [[buffer(0)]]) {
    VSOut out;
    out.pos = u.mvp * float4(in.modelPos.xyz, 1.0);
    float3 n = normalize((u.matModel * float4(in.normal.xyz, 0.0)).xyz);
    float lit = 0.45 + 0.55 * max(dot(n, normalize(float3(0.35, 0.85, 0.4))), 0.0);
    out.color = float4(u.colDiffuse.rgb * in.color.rgb * lit,
                       u.colDiffuse.a * in.color.a);
    out.uv = in.uv;
    out.pointSize = 1.0;
    return out;
}
