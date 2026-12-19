#include <metal_stdlib>
using namespace metal;
struct VSIn {
    float2 corner [[attribute(0)]];
    float4 dest [[attribute(1)]];
    float4 uv [[attribute(2)]];
    float4 color [[attribute(3)]];
    float4 params [[attribute(4)]];
};
struct VSOut {
    float4 pos [[position]];
    float4 color;
    float2 uv;
    float2 local;
    float4 params;
    float pointSize [[point_size]];
};
vertex VSOut main0(VSIn in [[stage_in]]) {
    VSOut out;
    out.pos = float4(in.dest.xy + in.corner * in.dest.zw, 0.0, 1.0);
    out.color = in.color;
    out.uv = in.uv.xy + in.corner * in.uv.zw;
    out.local = in.corner;
    out.params = in.params;
    out.pointSize = 1.0;
    return out;
}
