#version 450
// Selective precision: world position stays
// highp (fp16 there breaks positions/shadow bias on Mali,
// Galaxy A17; SwiftShader fp32 would hide it); color, uv and
// normal are mediump (bounded values, fp16 is plenty).
precision highp float;
precision highp int;
// rayndl lights module: lit vertex shader (see src/rayndl/lights.nim).
// Compiled to SPIR-V by tools/build_lights_shaders.sh and embedded
// as escaped strings; nothing is compiled on the device.
// Inputs use rayndl's fixed attribute locations and stay within
// the static-mesh layout (no clip position at location 0), so
// DrawModel/DrawMesh draw indexed from the persistent GPU buffers.
// The INSTANCED variant reads the per-instance matrix columns.
layout(location = 1) in vec4 vertexColor;
layout(location = 2) in vec2 vertexTexCoord;
layout(location = 4) in vec3 vertexPosition;
layout(location = 5) in vec4 vertexNormal;
#ifdef INSTANCED
layout(location = 9) in vec4 instanceCol0;
layout(location = 10) in vec4 instanceCol1;
layout(location = 11) in vec4 instanceCol2;
layout(location = 12) in vec4 instanceCol3;
layout(location = 13) in vec4 instanceColor;
#endif
layout(location = 0) out mediump vec4 fragColor;
layout(location = 1) out mediump vec2 fragTexCoord;
layout(location = 2) out highp vec3 fragWorldPos;
layout(location = 3) out mediump vec3 fragNormal;
// SDL_GPU: vertex uniforms live in descriptor set 1 (Vulkan).
// mvp/matModel/matNormal are auto-fed by rayndl on mesh draws.
layout(set = 1, binding = 0) uniform VertexUniforms {
    mat4 mvp;
    mat4 matModel;
    mat4 matNormal;
    vec4 windParams; // x: strength (m), y: speed, z: time (s,
                     // wrapped CPU-side), w: 1/full-sway height
    vec4 windDir;    // xy: wind direction in world XZ, normalized
} u;
// Wind sway (SetWind): vertices displace horizontally by a
// sine of time and world position, weighted by world height
// (pinned at y = 0, full sway at the configured height,
// smoothstep between) so trunks and poles stay planted while
// canopies, grass tops and flags move. A slow gust term
// breathes the amplitude and a perpendicular flutter keeps
// it from looking like a metronome. The shadow depth vertex
// shader runs the identical math, so shadows sway with the
// geometry. Strength 0 (the default) is an exact no-op.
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
        // World offset back into model space. transpose/scale^2
        // is the exact inverse for rotation + uniform scale
        // (the common case) and a close approximation otherwise;
        // wind is artistic, and lit/shadow use the same formula
        // so they always agree.
        float s2 = dot(model[0].xyz, model[0].xyz);
        pos += (transpose(mat3(model)) * offset) /
               max(s2, 1e-6);
        world = model * vec4(pos, 1.0);
    }
#ifdef INSTANCED
    gl_Position = u.mvp * world;
    // Cofactor matrix = det * inverse-transpose: correct
    // normals under non-uniform instance scale (mat3(model)
    // would tilt them toward the longest axis).
    vec3 n = cross(model[1].xyz, model[2].xyz) * vertexNormal.x +
             cross(model[2].xyz, model[0].xyz) * vertexNormal.y +
             cross(model[0].xyz, model[1].xyz) * vertexNormal.z;
#else
    gl_Position = u.mvp * vec4(pos, 1.0);
    vec3 n = mat3(u.matNormal) * vertexNormal.xyz;
#endif
    float nl = length(n);
    fragNormal = nl > 1e-6 ? n / nl : vec3(0.0, 1.0, 0.0);
    fragWorldPos = world.xyz;
#ifdef INSTANCED
    fragColor = vertexColor * instanceColor;
#else
    fragColor = vertexColor;
#endif
    // Unit-capsule marker (normal w = 1): the CPU capsule baked
    // its fixed-light diffuse into the vertex color before the
    // lights pass shaded it again; reproduce that factor here
    // from the world normal so the look is unchanged.
    if (vertexNormal.w > 0.5) {
        float lit = 0.45 + 0.55 * max(dot(fragNormal,
            normalize(vec3(0.35, 0.85, 0.4))), 0.0);
        fragColor.rgb *= lit;
    }
    fragTexCoord = vertexTexCoord;
    // Shadow clip is computed per shadow light in the fragment
    // shader from fragWorldPos (multiple shadow maps, one atlas).
}
