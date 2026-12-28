// rayndl lights module: shadow depth fragment shader, WGSL
// twin of shaders/lights_depth.frag (WebGPU via SDL_GPU;
// entrypoint "main"). Stores the fragment depth (the z of the
// position builtin, GLSL gl_FragCoord.z) in the red channel
// of an RGBA8 target. No samplers, no uniforms, no storage.
struct FSIn {
    @builtin(position) fragCoord: vec4f,
};
@fragment
fn main(input: FSIn) -> @location(0) vec4f {
    return vec4f(input.fragCoord.z, 0.0, 0.0, 1.0);
}
