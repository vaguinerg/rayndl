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
};
struct VSOut {
    float4 pos [[position]];
    float pointSize [[point_size]];
};
vertex VSOut main0(VSIn in [[stage_in]],
                   constant RayndlUniforms &u [[buffer(0)]]) {
    VSOut out;
#ifdef INSTANCED
    float4x4 model = float4x4(in.inst0, in.inst1, in.inst2, in.inst3);
    out.pos = u.mvp * model * float4(in.modelPos.xyz, 1.0);
#else
    out.pos = u.mvp * float4(in.modelPos.xyz, 1.0);
#endif
    out.pointSize = 1.0;
    return out;
}
