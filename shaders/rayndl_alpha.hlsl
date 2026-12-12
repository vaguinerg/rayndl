Texture2D uTex : register(t0, space2);
SamplerState uSampler : register(s0, space2);
struct PSInput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
};
float4 main(PSInput input) : SV_Target {
    float a = uTex.Sample(uSampler, input.uv).r;
    return float4(input.color.rgb, input.color.a * a);
}
