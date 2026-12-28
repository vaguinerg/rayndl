// rayndl slim 2D batch vertex shader, WGSL twin of
// shaders/rayndl_slim.vert (WebGPU via SDL_GPU; entrypoint
// "main"): 20-byte indexed vertices (clip-space xy float2, uv
// float2, unorm8x4 color) for the default-shader 2D/HUD/text
// batch. 2D clip positions always have z = 0 and w = 1, so they
// are not stored; the fragment shaders (color/tex/alpha) are
// shared with the full batch. No uniforms, no samplers.
struct VSIn {
    @location(0) inPos: vec2f,
    @location(1) inColor: vec4f,
    @location(2) inUV: vec2f,
};
struct VSOut {
    @builtin(position) pos: vec4f,
    @location(0) vColor: vec4f,
    @location(1) vUV: vec2f,
};
@vertex
fn main(input: VSIn) -> VSOut {
    var out: VSOut;
    out.pos = vec4f(input.inPos, 0.0, 1.0);
    out.vColor = input.inColor;
    out.vUV = input.inUV;
    return out;
}
