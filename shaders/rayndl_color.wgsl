// rayndl color fragment shader, WGSL twin of
// shaders/rayndl_color.frag (WebGPU via SDL_GPU; entrypoint
// "main"). No samplers, no uniforms; vUV is declared (unused)
// to match the shared vertex output interface, as in GLSL.
struct FSIn {
    @location(0) vColor: vec4f,
    @location(1) vUV: vec2f,
};
@fragment
fn main(input: FSIn) -> @location(0) vec4f {
    return input.vColor;
}
