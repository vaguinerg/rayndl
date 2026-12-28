// rayndl textured fragment shader, WGSL twin of
// shaders/rayndl_tex.frag (WebGPU via SDL_GPU; entrypoint
// "main").
// SDL_GPU WGSL convention: fragment samplers live in group 2,
// each sampled texture immediately followed by its sampler, in
// SDL bind slot order: slot 0 = texture binding 0, sampler
// binding 1. No uniforms.
@group(2) @binding(0) var uTex: texture_2d<f32>;
@group(2) @binding(1) var uSampler: sampler;
struct FSIn {
    @location(0) vColor: vec4f,
    @location(1) vUV: vec2f,
};
@fragment
fn main(input: FSIn) -> @location(0) vec4f {
    return input.vColor * textureSample(uTex, uSampler, input.vUV);
}
