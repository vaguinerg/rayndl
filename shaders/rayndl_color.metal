#include <metal_stdlib>
using namespace metal;
struct FSIn {
    float4 pos [[position]];
    float4 color;
    float2 uv;
};
fragment float4 main0(FSIn in [[stage_in]]) { return in.color; }
