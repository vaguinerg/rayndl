struct VSInput {
    float4 pos : TEXCOORD0;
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
    output.pos = input.pos;
    output.color = input.color;
    output.uv = input.uv;
    return output;
}
