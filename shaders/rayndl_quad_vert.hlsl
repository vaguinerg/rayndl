struct VSInput {
    float2 corner : TEXCOORD0;
    float4 dest : TEXCOORD1;
    float4 uv : TEXCOORD2;
    float4 color : TEXCOORD3;
    float4 params : TEXCOORD4;
};
struct VSOutput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
    float2 local : TEXCOORD2;
    float4 params : TEXCOORD3;
};
VSOutput main(VSInput input) {
    VSOutput output;
    output.pos = float4(input.dest.xy + input.corner * input.dest.zw, 0.0, 1.0);
    output.color = input.color;
    output.uv = input.uv.xy + input.corner * input.uv.zw;
    output.local = input.corner;
    output.params = input.params;
    return output;
}
