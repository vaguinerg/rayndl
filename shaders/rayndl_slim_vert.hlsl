// SlimVert attributes: clip xy float2, color unorm8x4, uv float2.
// z = 0, w = 1 for all 2D clip positions.
struct VSInput {
    float2 pos : TEXCOORD0;
    float4 color : TEXCOORD1;
    float2 uv : TEXCOORD2;
};
struct VSOutput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
};
VSOutput main(VSInput input) {
    VSOutput output;
    output.pos = float4(input.pos, 0.0, 1.0);
    output.color = input.color;
    output.uv = input.uv;
    return output;
}
