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
    float4 instColor [[attribute(13)]];
#endif
};
struct RayndlUniforms {
    float4x4 mvp;
    float4x4 matModel;
    float4x4 matNormal;
    float4 windParams; // x: strength (m), y: speed, z: time
                       // (s, wrapped CPU-side), w: 1/height
    float4 windDir;    // xy: wind direction in world XZ
};
// Wind sway (SetWind): identical math to the GLSL lit vertex
// shader (height-weighted sine + gust + flutter; the shadow
// depth shader runs the same). Strength 0 is an exact no-op.
static float3 windOffset(float3 world,
                         constant RayndlUniforms &u) {
    float strength = u.windParams.x;
    if (strength == 0.0) return float3(0.0);
    float w = clamp(world.y * u.windParams.w, 0.0, 1.0);
    w = w * w * (3.0 - 2.0 * w);
    float t = u.windParams.z * u.windParams.y;
    float phase = t + dot(world.xz, float2(0.35, 0.23)) +
                  world.y * 0.18;
    float gust = 0.65 + 0.375 *
        sin(t * 0.375 + dot(world.xz, float2(0.05, 0.03)));
    float2 dir = u.windDir.xy;
    float2 perp = float2(-dir.y, dir.x);
    float2 sway = dir * sin(phase) +
                  perp * 0.35 * sin(phase * 1.75 + 1.3);
    float2 xz = sway * (strength * w * gust);
    return float3(xz.x, 0.0, xz.y);
}
struct VSOut {
    float4 pos [[position]];
    half4 color;
    half2 uv;
    float3 worldPos;
    half3 normal;
    float pointSize [[point_size]];
};
vertex VSOut main0(VSIn in [[stage_in]],
                   constant RayndlUniforms &u [[buffer(0)]]) {
    VSOut out;
#ifdef INSTANCED
    float4x4 model = float4x4(in.inst0, in.inst1, in.inst2, in.inst3);
#else
    float4x4 model = u.matModel;
#endif
    float4 world = model * float4(in.modelPos.xyz, 1.0);
    float3 pos = in.modelPos.xyz;
    float3 offset = windOffset(world.xyz, u);
    if (any(offset != float3(0.0))) {
        // World offset back into model space (same formula as
        // GLSL; exact for rotation + uniform scale).
        float s2 = dot(model[0].xyz, model[0].xyz);
        float3x3 m3 = float3x3(model[0].xyz, model[1].xyz,
                               model[2].xyz);
        pos += (transpose(m3) * offset) / max(s2, 1e-6);
        world = model * float4(pos, 1.0);
    }
#ifdef INSTANCED
    out.pos = u.mvp * world;
    float3 n = cross(model[1].xyz, model[2].xyz) * in.normal.x +
               cross(model[2].xyz, model[0].xyz) * in.normal.y +
               cross(model[0].xyz, model[1].xyz) * in.normal.z;
#else
    out.pos = u.mvp * float4(pos, 1.0);
    float3 n = (u.matNormal * float4(in.normal.xyz, 0.0)).xyz;
#endif
    float nl = length(n);
    float3 nn = nl > 1e-6 ? n / nl : float3(0.0, 1.0, 0.0);
    out.normal = half3(nn);
    out.worldPos = world.xyz;
#ifdef INSTANCED
    out.color = half4(in.color * in.instColor);
#else
    out.color = half4(in.color);
#endif
    if (in.normal.w > 0.5) {
        float lit = 0.45 + 0.55 * max(dot(float3(out.normal),
            normalize(float3(0.35, 0.85, 0.4))), 0.0);
        out.color.rgb *= half(lit);
    }
    out.uv = half2(in.uv);
    // Shadow clip is computed per shadow light in the fragment
    // shader from worldPos (multiple shadow maps, one atlas).
    out.pointSize = 1.0;
    return out;
}
