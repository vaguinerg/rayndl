#version 450
// Full precision everywhere, declared explicitly: on Mali
// (Galaxy A17) RelaxedPrecision/mediump would run in fp16 and
// break world positions, shadow matrices and depth bias,
// while SwiftShader on desktop always computes fp32 and would
// hide the bug. No mediump/lowp in this module, on purpose.
precision highp float;
precision highp int;
// rayndl lights module: shadow depth vertex shader. Draws the
// scene from the sun into the shadow map; the fragment stage
// stores gl_FragCoord.z in the red channel of an RGBA8 target
// (a conservative format every Mali supports as color + sampler).
layout(location = 4) in vec3 vertexPosition;
#ifdef INSTANCED
layout(location = 9) in vec4 instanceCol0;
layout(location = 10) in vec4 instanceCol1;
layout(location = 11) in vec4 instanceCol2;
layout(location = 12) in vec4 instanceCol3;
#endif
layout(set = 1, binding = 0) uniform VertexUniforms {
    mat4 mvp;
    mat4 matModel;
    vec4 windParams; // x: strength (m), y: speed, z: time (s,
                     // wrapped CPU-side), w: 1/full-sway height
    vec4 windDir;    // xy: wind direction in world XZ, normalized
} u;
// Wind sway (SetWind): identical math to the lit vertex
// shader, so casters displace exactly as they draw and
// shadows sway with the geometry. Strength 0 (the default)
// is an exact no-op.
vec3 windOffset(vec3 world) {
    float strength = u.windParams.x;
    if (strength == 0.0) return vec3(0.0);
    float w = clamp(world.y * u.windParams.w, 0.0, 1.0);
    w = w * w * (3.0 - 2.0 * w);
    float t = u.windParams.z * u.windParams.y;
    float phase = t + dot(world.xz, vec2(0.35, 0.23)) +
                  world.y * 0.18;
    float gust = 0.65 + 0.375 *
        sin(t * 0.375 + dot(world.xz, vec2(0.05, 0.03)));
    vec2 dir = u.windDir.xy;
    vec2 perp = vec2(-dir.y, dir.x);
    vec2 sway = dir * sin(phase) +
                perp * 0.35 * sin(phase * 1.75 + 1.3);
    vec2 xz = sway * (strength * w * gust);
    return vec3(xz.x, 0.0, xz.y);
}
void main() {
#ifdef INSTANCED
    mat4 model = mat4(instanceCol0, instanceCol1,
                      instanceCol2, instanceCol3);
#else
    mat4 model = u.matModel;
#endif
    vec4 world = model * vec4(vertexPosition, 1.0);
    vec3 pos = vertexPosition;
    vec3 offset = windOffset(world.xyz);
    if (offset != vec3(0.0)) {
        // World offset back into model space (same formula as
        // the lit pass; exact for rotation + uniform scale).
        float s2 = dot(model[0].xyz, model[0].xyz);
        pos += (transpose(mat3(model)) * offset) /
               max(s2, 1e-6);
        world = model * vec4(pos, 1.0);
    }
#ifdef INSTANCED
    gl_Position = u.mvp * world;
#else
    gl_Position = u.mvp * vec4(pos, 1.0);
#endif
}
