#include <metal_stdlib>
using namespace metal;
// rayndl lights module: shadow depth vertex shader, Metal
// version of shaders/lights_depth.vert (see src/rayndl/lights.nim).
// The INSTANCED variant is resolved by
// tools/build_lights_shaders.sh.
struct VSIn {
    float4 modelPos [[attribute(4)]];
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
    float4 windParams; // x: strength (m), y: speed, z: time
                       // (s, wrapped CPU-side), w: 1/height
    float4 windDir;    // xy: wind direction in world XZ
};
// Wind sway (SetWind): identical math to the lit vertex
// shader, so shadows sway with the geometry. Strength 0
// (the default) is an exact no-op.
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
        float s2 = dot(model[0].xyz, model[0].xyz);
        float3x3 m3 = float3x3(model[0].xyz, model[1].xyz,
                               model[2].xyz);
        pos += (transpose(m3) * offset) / max(s2, 1e-6);
        world = model * float4(pos, 1.0);
    }
#ifdef INSTANCED
    out.pos = u.mvp * world;
#else
    out.pos = u.mvp * float4(pos, 1.0);
#endif
    out.pointSize = 1.0;
    return out;
}
