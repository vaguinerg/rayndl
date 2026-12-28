// rayndl VR distortion fragment shader, WGSL twin of
// shaders/rayndl_vr.frag (WebGPU via SDL_GPU; entrypoint
// "main"): side-by-side lens distortion with chromatic
// aberration, following raylib's distortion330.fs.
// Uniform block layout (96 bytes) is shared with vr.nim and
// matches the GLSL std140 block: six vec2f at offsets
// 0,8,16,24,32,40, then three vec4f at 48,64,80 (WGSL uniform
// layout gives the same offsets for these members).
// SDL_GPU WGSL convention: fragment samplers in group 2 (each
// sampled texture immediately followed by its sampler: slot 0
// = texture binding 0, sampler binding 1), fragment uniforms
// in group 3 binding 0.
// The three channel samples run unconditionally, before the
// out-of-bounds test: WGSL requires textureSample in uniform
// control flow, and the branch depends on the vUV varying.
// Sampling outside [0,1] is defined (sampler addressing), and
// the samples are discarded when out of bounds, as in GLSL.
@group(2) @binding(0) var uTex: texture_2d<f32>;
@group(2) @binding(1) var uSampler: sampler;
struct VrParams {
    leftLensCenter: vec2f,
    rightLensCenter: vec2f,
    leftScreenCenter: vec2f,
    rightScreenCenter: vec2f,
    scale: vec2f,
    scaleIn: vec2f,
    deviceWarpParam: vec4f,
    chromaAbParam: vec4f,
    colDiffuse: vec4f,
};
@group(3) @binding(0) var<uniform> u: VrParams;
struct FSIn {
    @location(0) vColor: vec4f,
    @location(1) vUV: vec2f,
};
@fragment
fn main(input: FSIn) -> @location(0) vec4f {
    let left = input.vUV.x < 0.5;
    let lensCenter = select(u.rightLensCenter, u.leftLensCenter, left);
    let screenCenter = select(u.rightScreenCenter,
                              u.leftScreenCenter, left);
    let theta = (input.vUV - lensCenter) * u.scaleIn;
    let rSq = theta.x * theta.x + theta.y * theta.y;
    let theta1 = theta * (u.deviceWarpParam.x +
                          u.deviceWarpParam.y * rSq +
                          u.deviceWarpParam.z * rSq * rSq +
                          u.deviceWarpParam.w * rSq * rSq * rSq);
    let thetaBlue = theta1 * (u.chromaAbParam.z +
                              u.chromaAbParam.w * rSq);
    let tcBlue = lensCenter + u.scale * thetaBlue;
    let tcGreen = lensCenter + u.scale * theta1;
    let thetaRed = theta1 * (u.chromaAbParam.x +
                             u.chromaAbParam.y * rSq);
    let tcRed = lensCenter + u.scale * thetaRed;
    let blue = textureSample(uTex, uSampler, tcBlue).b;
    let green = textureSample(uTex, uSampler, tcGreen).g;
    let red = textureSample(uTex, uSampler, tcRed).r;
    let outside = any((clamp(tcBlue,
                              screenCenter - vec2f(0.25, 0.5),
                              screenCenter + vec2f(0.25, 0.5)) -
                       tcBlue) != vec2f(0.0));
    if (outside) {
        return vec4f(0.0, 0.0, 0.0, 1.0);
    }
    return vec4f(red, green, blue, 1.0) * u.colDiffuse * input.vColor;
}
