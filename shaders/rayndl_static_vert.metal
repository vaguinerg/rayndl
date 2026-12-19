#include <metal_stdlib>
using namespace metal;
// rayndl static-mesh vertex shader family (see rayndl_static.vert
// for the four variants). The #ifdef blocks are resolved by
// tools/build_shaders.sh, which embeds one MSL string per variant
// (SDL compiles MSL at runtime, without defines).
// StaticVert attributes: color unorm8x4, uv float2, position
// float3, normal snorm8x4 (normalized formats arrive as float4);
// skinned adds bone ids/weights unorm8x4, instanced adds the
// instance matrix columns.
struct VSIn {
    float4 color [[attribute(1)]];
    float2 uv [[attribute(2)]];
    float3 modelPos [[attribute(4)]];
    float4 normal [[attribute(5)]];
#ifdef SKINNED
    float4 boneIds [[attribute(7)]];
    float4 boneWeights [[attribute(8)]];
#endif
#ifdef INSTANCED
    float4 inst0 [[attribute(9)]];
    float4 inst1 [[attribute(10)]];
    float4 inst2 [[attribute(11)]];
    float4 inst3 [[attribute(12)]];
    float4 instColor [[attribute(13)]];
#endif
};
struct Uniforms {
    float4x4 mvp;
    float4x4 matModel;
    float4 colDiffuse;
    float4 params; // x: 1 = CPU-style lighting, 0 = passthrough
#ifdef SKINNED
    float4x4 boneMatrices[128];
#endif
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
    float3 pos = in.modelPos;
    float3 nor = in.normal.xyz;
#ifdef SKINNED
    float4 w = in.boneWeights;
    float totalWeight = w.x + w.y + w.z + w.w;
    if (totalWeight > 1e-6) {
        float4x4 skin =
            w.x * u.boneMatrices[int(in.boneIds.x * 255.0 + 0.5)] +
            w.y * u.boneMatrices[int(in.boneIds.y * 255.0 + 0.5)] +
            w.z * u.boneMatrices[int(in.boneIds.z * 255.0 + 0.5)] +
            w.w * u.boneMatrices[int(in.boneIds.w * 255.0 + 0.5)];
        pos = (skin * float4(pos, 1.0)).xyz;
        nor = (skin * float4(nor, 0.0)).xyz;
    }
#endif
#ifdef INSTANCED
    float4x4 model = float4x4(in.inst0, in.inst1, in.inst2, in.inst3);
    out.pos = u.mvp * model * float4(pos, 1.0);
#else
    float4x4 model = u.matModel;
    out.pos = u.mvp * float4(pos, 1.0);
#endif
    float3 wn = cross(model[1].xyz, model[2].xyz) * nor.x +
                cross(model[2].xyz, model[0].xyz) * nor.y +
                cross(model[0].xyz, model[1].xyz) * nor.z;
    float nl = length(wn);
    float3 n = nl > 1e-6 ? wn / nl : float3(0.0);
    float lit = 0.45 + 0.55 * max(dot(n, normalize(float3(0.35, 0.85, 0.4))), 0.0);
    float4 instColor = float4(1.0);
#ifdef INSTANCED
    instColor = in.instColor;
#endif
    float4 litColor = float4(u.colDiffuse.rgb * in.color.rgb *
                                 instColor.rgb * lit,
                             u.colDiffuse.a * in.color.a *
                                 instColor.a);
    out.color = u.params.x > 1.5
        ? float4(u.colDiffuse.rgb * in.color.rgb * instColor.rgb,
                 u.colDiffuse.a * in.color.a * instColor.a)
        : mix(in.color, litColor, u.params.x);
    out.uv = in.uv;
    out.pointSize = 1.0;
    return out;
}
