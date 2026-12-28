// rayndl lights module: lit vertex shader, WGSL twin of
// shaders/lights_lit.vert (WebGPU via SDL_GPU; entrypoint
// "main"; see src/rayndl/lights.nim). WGSL is always full
// precision (no mediump), so the GLSL selective-precision
// declarations have no twin; values and math are identical.
// Inputs use rayndl's fixed attribute locations and stay within
// the static-mesh layout (no clip position at location 0), so
// DrawModel/DrawMesh draw indexed from the persistent GPU buffers.
// The INSTANCED variant reads the per-instance matrix columns.
// This file is a template: tools/build_lights_shaders.sh
// resolves the INSTANCED ifdef blocks (WGSL has no
// preprocessor) and embeds both variants as separate strings;
// do not feed this template itself to SDL.
// SDL_GPU WGSL convention: vertex uniforms live in group 1
// binding 0 (one uniform buffer, SDL slot 0). No samplers, no
// storage buffers. Uniform layout matches the GLSL std140
// block (mvp 0, matModel 64, matNormal 128, windParams 192,
// windDir 208).
struct VSIn {
    @location(1) vertexColor: vec4f,
    @location(2) vertexTexCoord: vec2f,
    @location(4) vertexPosition: vec3f,
    @location(5) vertexNormal: vec4f,
#ifdef INSTANCED
    @location(9) instanceCol0: vec4f,
    @location(10) instanceCol1: vec4f,
    @location(11) instanceCol2: vec4f,
    @location(12) instanceCol3: vec4f,
    @location(13) instanceColor: vec4f,
#endif
};
struct VSOut {
    @builtin(position) pos: vec4f,
    @location(0) fragColor: vec4f,
    @location(1) fragTexCoord: vec2f,
    @location(2) fragWorldPos: vec3f,
    @location(3) fragNormal: vec3f,
};
// mvp/matModel/matNormal are auto-fed by rayndl on mesh draws.
struct VertexUniforms {
    mvp: mat4x4f,
    matModel: mat4x4f,
    matNormal: mat4x4f,
    windParams: vec4f, // x: strength (m), y: speed, z: time (s,
                       // wrapped CPU-side), w: 1/full-sway height
    windDir: vec4f,    // xy: wind direction in world XZ, normalized
};
@group(1) @binding(0) var<uniform> u: VertexUniforms;
// Wind sway (SetWind): vertices displace horizontally by a
// sine of time and world position, weighted by world height
// (pinned at y = 0, full sway at the configured height,
// smoothstep between) so trunks and poles stay planted while
// canopies, grass tops and flags move. A slow gust term
// breathes the amplitude and a perpendicular flutter keeps
// it from looking like a metronome. The shadow depth vertex
// shader runs the identical math, so shadows sway with the
// geometry. Strength 0 (the default) is an exact no-op.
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
fn main(input: VSIn) -> VSOut {
    var out: VSOut;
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
        // World offset back into model space. transpose/scale^2
        // is the exact inverse for rotation + uniform scale
        // (the common case) and a close approximation otherwise;
        // wind is artistic, and lit/shadow use the same formula
        // so they always agree.
        let s2 = dot(model[0].xyz, model[0].xyz);
        let model3 = mat3x3f(model[0].xyz, model[1].xyz,
                             model[2].xyz);
        pos += (transpose(model3) * offset) / max(s2, 1e-6);
        world = model * vec4f(pos, 1.0);
    }
#ifdef INSTANCED
    out.pos = u.mvp * world;
    // Cofactor matrix = det * inverse-transpose: correct
    // normals under non-uniform instance scale (mat3(model)
    // would tilt them toward the longest axis).
    let n = cross(model[1].xyz, model[2].xyz) * input.vertexNormal.x +
            cross(model[2].xyz, model[0].xyz) * input.vertexNormal.y +
            cross(model[0].xyz, model[1].xyz) * input.vertexNormal.z;
#else
    out.pos = u.mvp * vec4f(pos, 1.0);
    let n = mat3x3f(u.matNormal[0].xyz, u.matNormal[1].xyz,
                    u.matNormal[2].xyz) * input.vertexNormal.xyz;
#endif
    let nl = length(n);
    let fragNormal = select(vec3f(0.0, 1.0, 0.0), n / nl, nl > 1e-6);
    out.fragNormal = fragNormal;
    out.fragWorldPos = world.xyz;
#ifdef INSTANCED
    out.fragColor = input.vertexColor * input.instanceColor;
#else
    out.fragColor = input.vertexColor;
#endif
    // Unit-capsule marker (normal w = 1): the CPU capsule baked
    // its fixed-light diffuse into the vertex color before the
    // lights pass shaded it again; reproduce that factor here
    // from the world normal so the look is unchanged.
    if (input.vertexNormal.w > 0.5) {
        let lit = 0.45 + 0.55 * max(dot(fragNormal,
            normalize(vec3f(0.35, 0.85, 0.4))), 0.0);
        out.fragColor = vec4f(out.fragColor.rgb * lit,
                              out.fragColor.a);
    }
    out.fragTexCoord = input.vertexTexCoord;
    // Shadow clip is computed per shadow light in the fragment
    // shader from fragWorldPos (multiple shadow maps, one atlas).
    return out;
}
