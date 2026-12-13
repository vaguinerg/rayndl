#include <metal_stdlib>
using namespace metal;
// rayndl lights module: shadow depth fragment shader, Metal
// version of shaders/lights_depth.frag (see src/rayndl/lights.nim).
// Stores the fragment depth in the red channel of an RGBA8 target.
struct FSIn {
    float4 pos [[position]];
};
fragment float4 main0(FSIn in [[stage_in]]) {
    return float4(in.pos.z, 0.0, 0.0, 1.0);
}
