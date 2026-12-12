// rayndl VR distortion pixel shader (HLSL twin of rayndl_vr.frag).
// SDL_GPU (D3D12): samplers at (t0/s0, space2), uniforms at (b0, space3).
Texture2D uTex : register(t0, space2);
SamplerState uSampler : register(s0, space2);
cbuffer VrParams : register(b0, space3) {
    float2 leftLensCenter;
    float2 rightLensCenter;
    float2 leftScreenCenter;
    float2 rightScreenCenter;
    float2 scale;
    float2 scaleIn;
    float4 deviceWarpParam;
    float4 chromaAbParam;
    float4 colDiffuse;
};
struct PSInput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
};
float4 main(PSInput input) : SV_Target {
    float2 lensCenter = input.uv.x < 0.5 ? leftLensCenter : rightLensCenter;
    float2 screenCenter = input.uv.x < 0.5 ? leftScreenCenter
                                           : rightScreenCenter;
    float2 theta = (input.uv - lensCenter) * scaleIn;
    float rSq = theta.x * theta.x + theta.y * theta.y;
    float2 theta1 = theta * (deviceWarpParam.x + deviceWarpParam.y * rSq +
                             deviceWarpParam.z * rSq * rSq +
                             deviceWarpParam.w * rSq * rSq * rSq);
    float2 thetaBlue = theta1 * (chromaAbParam.z + chromaAbParam.w * rSq);
    float2 tcBlue = lensCenter + scale * thetaBlue;
    if (any(clamp(tcBlue, screenCenter - float2(0.25, 0.5),
                  screenCenter + float2(0.25, 0.5)) - tcBlue)) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }
    float blue = uTex.Sample(uSampler, tcBlue).b;
    float2 tcGreen = lensCenter + scale * theta1;
    float green = uTex.Sample(uSampler, tcGreen).g;
    float2 thetaRed = theta1 * (chromaAbParam.x + chromaAbParam.y * rSq);
    float2 tcRed = lensCenter + scale * thetaRed;
    float red = uTex.Sample(uSampler, tcRed).r;
    return float4(red, green, blue, 1.0) * colDiffuse * input.color;
}
