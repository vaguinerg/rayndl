// Instanced 2D quad vertex shader, WGSL twin of
// shaders/rayndl_quad.vert (WebGPU via SDL_GPU; entrypoint
// "main"): unit corner (slot 0) + per-instance dest clip rect,
// uv rect, color and SDF params (slot 1, 64 bytes).
// No uniforms, no samplers.
struct VSIn {
    @location(0) inCorner: vec2f,
    @location(1) inDest: vec4f,   // clip x, y(top), w, -h
    @location(2) inUv: vec4f,     // u, v, uw, vh
    @location(3) inColor: vec4f,
    @location(4) inParams: vec4f, // kind, a, b, aspect
};
struct VSOut {
    @builtin(position) pos: vec4f,
    @location(0) vColor: vec4f,
    @location(1) vUV: vec2f,
    @location(2) vLocal: vec2f,
    @location(3) vParams: vec4f,
};
@vertex
fn main(input: VSIn) -> VSOut {
    var out: VSOut;
    let clip = input.inDest.xy + input.inCorner * input.inDest.zw;
    out.pos = vec4f(clip, 0.0, 1.0);
    out.vColor = input.inColor;
    out.vUV = input.inUv.xy + input.inCorner * input.inUv.zw;
    out.vLocal = input.inCorner;
    out.vParams = input.inParams;
    return out;
}
