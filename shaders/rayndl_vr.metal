#include <metal_stdlib>
using namespace metal;
// rayndl VR distortion fragment shader (MSL twin of rayndl_vr.frag).
struct FSIn {
    float4 pos [[position]];
    float4 color;
    float2 uv;
};
struct VrParams {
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
fragment float4 main0(FSIn in [[stage_in]],
                      texture2d<float> uTex [[texture(0)]],
                      sampler uSampler [[sampler(0)]],
                      constant VrParams &u [[buffer(0)]]) {
    float2 lensCenter = in.uv.x < 0.5 ? u.leftLensCenter : u.rightLensCenter;
    float2 screenCenter = in.uv.x < 0.5 ? u.leftScreenCenter
                                        : u.rightScreenCenter;
    float2 theta = (in.uv - lensCenter) * u.scaleIn;
    float rSq = theta.x * theta.x + theta.y * theta.y;
    float2 theta1 = theta * (u.deviceWarpParam.x + u.deviceWarpParam.y * rSq +
                             u.deviceWarpParam.z * rSq * rSq +
                             u.deviceWarpParam.w * rSq * rSq * rSq);
    float2 thetaBlue = theta1 * (u.chromaAbParam.z + u.chromaAbParam.w * rSq);
    float2 tcBlue = lensCenter + u.scale * thetaBlue;
    if (any(clamp(tcBlue, screenCenter - float2(0.25, 0.5),
                  screenCenter + float2(0.25, 0.5)) - tcBlue)) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }
    float blue = uTex.sample(uSampler, tcBlue).b;
    float2 tcGreen = lensCenter + u.scale * theta1;
    float green = uTex.sample(uSampler, tcGreen).g;
    float2 thetaRed = theta1 * (u.chromaAbParam.x + u.chromaAbParam.y * rSq);
    float2 tcRed = lensCenter + u.scale * thetaRed;
    float red = uTex.sample(uSampler, tcRed).r;
    return float4(red, green, blue, 1.0) * u.colDiffuse * in.color;
}
