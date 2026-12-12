// SDL_GPU (D3D12): samplers de pixel shader em (t0/s0, space2).
Texture2D uTex : register(t0, space2);
SamplerState uSampler : register(s0, space2);
struct PSInput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
};
float4 main(PSInput input) : SV_Target {
    return input.color * uTex.Sample(uSampler, input.uv);
}
