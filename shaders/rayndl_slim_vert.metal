#include <metal_stdlib>
using namespace metal;
// SlimVert attributes: clip xy float2, color unorm8x4 (arrives as
// float4), uv float2. z = 0, w = 1 for all 2D clip positions.
struct VSIn {
    float2 pos [[attribute(0)]];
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
    out.pos = float4(in.pos, 0.0, 1.0);
    out.color = in.color;
    out.uv = in.uv;
    out.pointSize = 1.0;
    return out;
}
