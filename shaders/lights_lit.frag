#version 450
// Embedded precompiled SPIR-V (tools/build_lights_shaders.sh,
// glslc from NDK r27c, plain SPIR-V 1.0 like every other rayndl
// shader). Point lights live in a readonly SSBO (below), so
// the count is dynamic; no glslc needed to build a game.
// Selective precision: world position and shadow clip stay
// highp (fp16 there breaks positions/shadow bias on Mali,
// Galaxy A17; SwiftShader fp32 would hide it), while color,
// normal and light accumulation are mediump: on Mali that is
// real fp16 with roughly double ALU/interpolation throughput,
// and values there are bounded (colors, unit vectors), so
// fp16 range/precision is plenty.
precision highp float;
precision highp int;
// rayndl lights module: lit fragment shader. Deliberately simple:
// ambient + Lambert diffuse + a small Blinn specular, one shadowed
// directional "sun" and dynamic point lights (SSBO) without shadows.
// No PBR, no normal maps, no deferred anything.
layout(location = 0) in mediump vec4 fragColor;
layout(location = 1) in mediump vec2 fragTexCoord;
layout(location = 2) in highp vec3 fragWorldPos;
layout(location = 3) in mediump vec3 fragNormal;
layout(location = 4) in highp vec3 fragLightClip;
layout(location = 0) out vec4 outColor;
// SDL_GPU: fragment samplers live in descriptor set 2 (Vulkan).
// texture0 is the material diffuse map, bound by rayndl per draw.
layout(set = 2, binding = 0) uniform sampler2D texture0;
layout(set = 2, binding = 1) uniform sampler2D shadowMap;
// SDL_GPU: fragment uniforms live in descriptor set 3 (Vulkan).
// colDiffuse is auto-fed by rayndl on mesh draws.
layout(set = 3, binding = 0) uniform FragmentUniforms {
    vec4 ambient;      // rgb: ambient color * intensity
    vec4 sunDir;       // xyz: direction TO the sun (unit), w: shadows on
    vec4 sunColor;     // rgb: sun color * intensity
    vec4 viewPos;      // xyz: camera position
    vec4 pointLightParams; // x: live point light count
    vec4 colDiffuse;   // material diffuse color * draw tint
    vec4 shadowParams; // x: shadow texel size, y: depth bias
} u;
// Point lights: readonly SSBO, std430, dynamic count (the live
// count is u.pointLightParams.x). SDL_GPU fragment descriptor
// set 2 order is samplers first, then storage buffers, with no
// gaps: texture0 = 0, shadowMap = 1, this buffer = 2. The
// module binds it only for the lit pass and unbinds it right
// after, so it cannot leak into later scenes.
struct PointLight {
    vec4 pos;   // xyz: position, w: range (0 = off)
    vec4 color; // rgb: color * intensity, w: 1/range
};
layout(std430, set = 2, binding = 2) readonly buffer PointLights {
    PointLight lights[];
} pointLights;

mediump float shadowFactor(mediump vec3 n, mediump vec3 l) {
    if (u.sunDir.w < 0.5) return 1.0;
    // Orthographic sun projection: clip w is always 1, so the
    // varying is already xyz (no per-pixel division).
    highp vec3 p = fragLightClip;
    if (p.x < -1.0 || p.x > 1.0 || p.y < -1.0 || p.y > 1.0 ||
        p.z < 0.0 || p.z > 1.0) return 1.0;
    vec2 uv = p.xy * 0.5 + 0.5;
    uv.y = 1.0 - uv.y; // render targets sample flipped in rayndl
    float bias = max(u.shadowParams.y * (1.0 - dot(n, l)),
                     u.shadowParams.y * 0.25);
    // 3x3 PCF. textureLod with explicit lod 0: sampling inside
    // divergent control flow must not rely on implicit derivatives
    // (that broke shadows on Mali before).
    mediump float sum = 0.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            vec2 tap = uv + vec2(float(x), float(y)) *
                       u.shadowParams.x;
            float stored = textureLod(shadowMap, tap, 0.0).r;
            sum += (p.z - bias > stored) ? 0.0 : 1.0;
        }
    }
    return sum / 9.0;
}

mediump float pow32(mediump float x) {
    // pow(x, 32) by squaring: cheaper than the pow instruction
    // on mobile GPUs, same result for x in [0, 1].
    mediump float x2 = x * x;
    mediump float x4 = x2 * x2;
    mediump float x8 = x4 * x4;
    mediump float x16 = x8 * x8;
    return x16 * x16;
}

void main() {
    mediump vec4 tex = texture(texture0, fragTexCoord);
    mediump vec3 albedo = tex.rgb * fragColor.rgb * u.colDiffuse.rgb;
    mediump float alpha = tex.a * fragColor.a * u.colDiffuse.a;
    mediump vec3 n = normalize(fragNormal);
    mediump vec3 viewDir = normalize(
        vec3(u.viewPos.xyz - fragWorldPos));

    mediump vec3 light = vec3(u.ambient.rgb);

    // Sun (directional, shadowed). Direction arrives unit-length
    // from the CPU. Gate: a face turned away from the sun pays
    // no PCF taps and no specular.
    mediump vec3 l = vec3(u.sunDir.xyz);
    mediump float diff = dot(n, l);
    if (diff > 0.0) {
        mediump float shadow = shadowFactor(n, l);
        light += vec3(u.sunColor.rgb) * diff * shadow;
        mediump vec3 halfDir = normalize(l + viewDir);
        light += vec3(u.sunColor.rgb) * shadow *
                 pow32(max(dot(n, halfDir), 0.0)) * 0.25 * diff;
    }

    // Point lights (no shadows, quadratic falloff to range).
    // Early-out on squared distance before sqrt/division/pow,
    // and the light color is only read when in range and
    // facing: out-of-range lights cost one SSBO vec4 read and
    // a dot product, nothing else.
    int lightCount = int(u.pointLightParams.x);
    for (int i = 0; i < lightCount; i++) {
        highp vec4 lp = pointLights.lights[i].pos;
        float range = lp.w;
        if (range <= 0.0) continue;
        highp vec3 toLight = lp.xyz - fragWorldPos;
        float dist2 = dot(toLight, toLight);
        if (dist2 > range * range) continue;
        float dist = sqrt(dist2);
        mediump vec3 pl = vec3(toLight / max(dist, 1e-4));
        mediump float pdiff = dot(n, pl);
        if (pdiff <= 0.0) continue;
        highp vec4 lc = pointLights.lights[i].color;
        mediump float att = clamp(1.0 - dist * lc.w, 0.0, 1.0);
        att *= att;
        mediump vec3 col = vec3(lc.rgb);
        light += col * pdiff * att;
        mediump vec3 phalf = normalize(pl + viewDir);
        light += col * att *
                 pow32(max(dot(n, phalf), 0.0)) * 0.25 * pdiff;
    }

    outColor = vec4(albedo * light, alpha);
}
