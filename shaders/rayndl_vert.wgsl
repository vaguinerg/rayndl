// rayndl vertex shader, WGSL twin of shaders/rayndl.vert
// (WebGPU via SDL_GPU; entrypoint "main"). Position already
// arrives in clip space (2D/3D projection happens on the CPU),
// color and uv per vertex. No uniforms, no samplers.
struct VSIn {
    @location(0) inPos: vec4f,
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
    out.pos = input.inPos;
    out.vColor = input.inColor;
    out.vUV = input.inUV;
    return out;
}
