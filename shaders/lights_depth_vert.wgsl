// rayndl lights module: shadow depth vertex shader, WGSL twin
// of shaders/lights_depth.vert (WebGPU via SDL_GPU; entrypoint
// "main"). Draws the scene from the sun into the shadow map;
// the fragment stage stores the fragment depth in the red
// channel of an RGBA8 target (a conservative format every Mali
// supports as color + sampler). WGSL is always full precision
// (no mediump), so the GLSL highp declarations have no twin.
// This file is a template: tools/build_lights_shaders.sh
// resolves the INSTANCED ifdef blocks (WGSL has no
// preprocessor) and embeds both variants as separate strings;
// do not feed this template itself to SDL.
// SDL_GPU WGSL convention: vertex uniforms live in group 1
// binding 0 (one uniform buffer, SDL slot 0). No samplers, no
// storage buffers. Uniform layout matches the GLSL std140
// block (mvp 0, matModel 64, windParams 128, windDir 144).
struct VSIn {
    @location(4) vertexPosition: vec3f,
#ifdef INSTANCED
    @location(9) instanceCol0: vec4f,
    @location(10) instanceCol1: vec4f,
    @location(11) instanceCol2: vec4f,
    @location(12) instanceCol3: vec4f,
#endif
};
struct VertexUniforms {
    mvp: mat4x4f,
    matModel: mat4x4f,
    windParams: vec4f, // x: strength (m), y: speed, z: time (s,
                       // wrapped CPU-side), w: 1/full-sway height
    windDir: vec4f,    // xy: wind direction in world XZ, normalized
};
@group(1) @binding(0) var<uniform> u: VertexUniforms;
// Wind sway (SetWind): identical math to the lit vertex
// shader, so casters displace exactly as they draw and
// shadows sway with the geometry. Strength 0 (the default)
// is an exact no-op.
fn windOffset(world: vec3f) -> vec3f {
    let strength = u.windParams.x;
    if (strength == 0.0) {
        return vec3f(0.0);
    }
    var w = clamp(world.y * u.windParams.w, 0.0, 1.0);
    w = w * w * (3.0 - 2.0 * w);
    let t = u.windParams.z * u.windParams.y;
    let phase = t + dot(world.xz, vec2f(0.35, 0.23)) +
                world.y * 0.18;
    let gust = 0.65 + 0.375 *
        sin(t * 0.375 + dot(world.xz, vec2f(0.05, 0.03)));
    let dir = u.windDir.xy;
    let perp = vec2f(-dir.y, dir.x);
    let sway = dir * sin(phase) +
               perp * 0.35 * sin(phase * 1.75 + 1.3);
    let xz = sway * (strength * w * gust);
    return vec3f(xz.x, 0.0, xz.y);
}
@vertex
fn main(input: VSIn) -> @builtin(position) vec4f {
#ifdef INSTANCED
    let model = mat4x4f(input.instanceCol0, input.instanceCol1,
                        input.instanceCol2, input.instanceCol3);
#else
    let model = u.matModel;
#endif
    var world = model * vec4f(input.vertexPosition, 1.0);
    var pos = input.vertexPosition;
    let offset = windOffset(world.xyz);
    if (any(offset != vec3f(0.0))) {
        // World offset back into model space (same formula as
        // the lit pass; exact for rotation + uniform scale).
        let s2 = dot(model[0].xyz, model[0].xyz);
        let model3 = mat3x3f(model[0].xyz, model[1].xyz,
                             model[2].xyz);
        pos += (transpose(model3) * offset) / max(s2, 1e-6);
        world = model * vec4f(pos, 1.0);
    }
#ifdef INSTANCED
    return u.mvp * world;
#else
    return u.mvp * vec4f(pos, 1.0);
#endif
}
