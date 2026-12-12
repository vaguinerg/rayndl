#include <metal_stdlib>
using namespace metal;
struct VSIn {
    float4 pos [[attribute(0)]];
    float4 color [[attribute(1)]];
    float2 uv [[attribute(2)]];
};
struct VSOut {
    float4 pos [[position]];
    float4 color;
    float2 uv;
    float pointSize [[point_size]];
};
vertex VSOut main0(VSIn in [[stage_in]]) {
    VSOut out;
    out.pos = in.pos;
    out.color = in.color;
    out.uv = in.uv;
    out.pointSize = 1.0;
    return out;
}
