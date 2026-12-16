#include <metal_stdlib>
using namespace metal;
// rayndl lights module: lit vertex shader, Metal version of
// shaders/lights_lit.vert (same attributes, uniforms and math;
// see src/rayndl/lights.nim). The INSTANCED variant is resolved
// by tools/build_lights_shaders.sh, which embeds one MSL string
// per variant (SDL compiles MSL at runtime, without defines).
// Attribute locations match rayndl's fixed layout, so models
// draw indexed from the persistent static GPU buffers.
struct VSIn {
    float4 color [[attribute(1)]];
    float2 uv [[attribute(2)]];
    float4 modelPos [[attribute(4)]];
    float4 normal [[attribute(5)]];
#ifdef INSTANCED
    float4 inst0 [[attribute(9)]];
    float4 inst1 [[attribute(10)]];
    float4 inst2 [[attribute(11)]];
    float4 inst3 [[attribute(12)]];
#endif
};
struct RayndlUniforms {
    float4x4 mvp;
    float4x4 matModel;
    float4x4 matNormal;
    float4x4 lightViewProj;
    float4 shadowOffset; // x: normal offset in world units
};
struct VSOut {
    float4 pos [[position]];
    half4 color;
    half2 uv;
    float3 worldPos;
    half3 normal;
    float3 lightClip;
    float pointSize [[point_size]];
};
vertex VSOut main0(VSIn in [[stage_in]],
                   constant RayndlUniforms &u [[buffer(0)]]) {
    VSOut out;
#ifdef INSTANCED
    float4x4 model = float4x4(in.inst0, in.inst1, in.inst2, in.inst3);
    float4 world = model * float4(in.modelPos.xyz, 1.0);
    out.pos = u.mvp * world;
    float3 n = (model * float4(in.normal.xyz, 0.0)).xyz;
#else
    float4 world = u.matModel * float4(in.modelPos.xyz, 1.0);
    out.pos = u.mvp * float4(in.modelPos.xyz, 1.0);
    float3 n = (u.matNormal * float4(in.normal.xyz, 0.0)).xyz;
#endif
    float nl = length(n);
    float3 nn = nl > 1e-6 ? n / nl : float3(0.0, 1.0, 0.0);
    out.normal = half3(nn);
    out.worldPos = world.xyz;
    out.color = half4(in.color);
    out.uv = half2(in.uv);
    // Sample the shadow map slightly off the surface along the
    // normal: cheap, robust acne protection on mobile GPUs.
    float3 shadowPos = world.xyz + nn * u.shadowOffset.x;
    // Ortho sun projection: w is always 1, pass xyz only.
    out.lightClip = (u.lightViewProj * float4(shadowPos, 1.0)).xyz;
    out.pointSize = 1.0;
    return out;
}
