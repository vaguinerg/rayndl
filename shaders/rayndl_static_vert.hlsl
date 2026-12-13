struct VSInput {
    float4 color : TEXCOORD1;
    float2 uv : TEXCOORD2;
    float4 modelPos : TEXCOORD4;
    float4 normal : TEXCOORD5;
};
struct VSOutput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
};
cbuffer StaticUniforms : register(b0, space1) {
    float4x4 mvp;
    float4x4 matModel;
    float4 colDiffuse;
};
VSOutput main(VSInput input) {
    VSOutput output;
    output.pos = mul(mvp, float4(input.modelPos.xyz, 1.0));
    float3 n = normalize(mul((float3x3)matModel, input.normal.xyz));
    float lit = 0.45 + 0.55 * max(dot(n, normalize(float3(0.35, 0.85, 0.4))), 0.0);
    output.color = float4(colDiffuse.rgb * input.color.rgb * lit,
                          colDiffuse.a * input.color.a);
    output.uv = input.uv;
    return output;
}
