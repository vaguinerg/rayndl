#version 450
// rayndl VR distortion fragment shader: side-by-side lens distortion
// with chromatic aberration, following raylib's distortion330.fs.
// Uniform block layout (std140, 96 bytes) is shared with vr.nim:
//   vec2 leftLensCenter, rightLensCenter, leftScreenCenter,
//        rightScreenCenter, scale, scaleIn;
//   vec4 deviceWarpParam, chromaAbParam, colDiffuse;
layout(location = 0) in vec4 vColor;
layout(location = 1) in vec2 vUV;
layout(location = 0) out vec4 outColor;
// SDL_GPU: fragment samplers in set 2, fragment uniforms in set 3.
layout(set = 2, binding = 0) uniform sampler2D uTex;
layout(set = 3, binding = 0) uniform VrParams {
    vec2 leftLensCenter;
    vec2 rightLensCenter;
    vec2 leftScreenCenter;
    vec2 rightScreenCenter;
    vec2 scale;
    vec2 scaleIn;
    vec4 deviceWarpParam;
    vec4 chromaAbParam;
    vec4 colDiffuse;
};
void main() {
    vec2 lensCenter = vUV.x < 0.5 ? leftLensCenter : rightLensCenter;
    vec2 screenCenter = vUV.x < 0.5 ? leftScreenCenter : rightScreenCenter;
    vec2 theta = (vUV - lensCenter) * scaleIn;
    float rSq = theta.x * theta.x + theta.y * theta.y;
    vec2 theta1 = theta * (deviceWarpParam.x + deviceWarpParam.y * rSq +
                           deviceWarpParam.z * rSq * rSq +
                           deviceWarpParam.w * rSq * rSq * rSq);
    vec2 thetaBlue = theta1 * (chromaAbParam.z + chromaAbParam.w * rSq);
    vec2 tcBlue = lensCenter + scale * thetaBlue;
    if (any(bvec2(clamp(tcBlue, screenCenter - vec2(0.25, 0.5),
                        screenCenter + vec2(0.25, 0.5)) - tcBlue))) {
        outColor = vec4(0.0, 0.0, 0.0, 1.0);
    } else {
        float blue = texture(uTex, tcBlue).b;
        vec2 tcGreen = lensCenter + scale * theta1;
        float green = texture(uTex, tcGreen).g;
        vec2 thetaRed = theta1 * (chromaAbParam.x + chromaAbParam.y * rSq);
        vec2 tcRed = lensCenter + scale * thetaRed;
        float red = texture(uTex, tcRed).r;
        outColor = vec4(red, green, blue, 1.0) * colDiffuse * vColor;
    }
}
