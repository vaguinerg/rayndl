#version 450
// Embedded precompiled SPIR-V (tools/build_lights_shaders.sh,
// glslc from NDK r27c, plain SPIR-V 1.0 like every other rayndl
// shader). Point lights live in a readonly SSBO (below), so
// the count is dynamic; no glslc needed to build a game.
// Full precision everywhere, declared explicitly: on Mali
// (Galaxy A17) RelaxedPrecision/mediump would run in fp16 and
// break world positions, shadow matrices and depth bias,
// while SwiftShader on desktop always computes fp32 and would
// hide the bug. No mediump/lowp in this module, on purpose.
precision highp float;
precision highp int;
// rayndl lights module: lit fragment shader. Deliberately simple:
// ambient + Lambert diffuse + a small Blinn specular, one shadowed
// directional "sun" and dynamic point lights (SSBO) without shadows.
// No PBR, no normal maps, no deferred anything.
layout(location = 0) in vec4 fragColor;
layout(location = 1) in vec2 fragTexCoord;
layout(location = 2) in highp vec3 fragWorldPos;
layout(location = 3) in highp vec3 fragNormal;
layout(location = 4) in highp vec4 fragLightClip;
layout(location = 0) out vec4 outColor;
// SDL_GPU: fragment samplers live in descriptor set 2 (Vulkan).
// texture0 is the material diffuse map, bound by rayndl per draw.
layout(set = 2, binding = 0) uniform sampler2D texture0;
layout(set = 2, binding = 1) uniform sampler2D shadowMap;
// SDL_GPU: fragment uniforms live in descriptor set 3 (Vulkan).
// colDiffuse is auto-fed by rayndl on mesh draws.
layout(set = 3, binding = 0) uniform FragmentUniforms {
    vec4 ambient;      // rgb: ambient color * intensity
    vec4 sunDir;       // xyz: direction TO the sun, w: shadows on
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
    vec4 color; // rgb: color * intensity
};
layout(std430, set = 2, binding = 2) readonly buffer PointLights {
    PointLight lights[];
} pointLights;

float shadowFactor(vec3 n, vec3 l) {
    if (u.sunDir.w < 0.5) return 1.0;
    vec3 p = fragLightClip.xyz / fragLightClip.w;
    if (p.x < -1.0 || p.x > 1.0 || p.y < -1.0 || p.y > 1.0 ||
        p.z < 0.0 || p.z > 1.0) return 1.0;
    vec2 uv = p.xy * 0.5 + 0.5;
    uv.y = 1.0 - uv.y; // render targets sample flipped in rayndl
    float bias = max(u.shadowParams.y * (1.0 - dot(n, l)),
                     u.shadowParams.y * 0.25);
    // 3x3 PCF. textureLod with explicit lod 0: sampling inside
    // divergent control flow must not rely on implicit derivatives
    // (that broke shadows on Mali before).
    float sum = 0.0;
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

void main() {
    vec4 tex = texture(texture0, fragTexCoord);
    vec3 albedo = tex.rgb * fragColor.rgb * u.colDiffuse.rgb;
    float alpha = tex.a * fragColor.a * u.colDiffuse.a;
    vec3 n = normalize(fragNormal);
    vec3 viewDir = normalize(u.viewPos.xyz - fragWorldPos);

    vec3 light = u.ambient.rgb;

    // Sun (directional, shadowed).
    vec3 l = normalize(u.sunDir.xyz);
    float diff = max(dot(n, l), 0.0);
    float shadow = shadowFactor(n, l);
    light += u.sunColor.rgb * diff * shadow;
    vec3 halfDir = normalize(l + viewDir);
    light += u.sunColor.rgb * shadow *
             pow(max(dot(n, halfDir), 0.0), 32.0) * 0.25 * diff;

    // Point lights (no shadows, quadratic falloff to range).
    int lightCount = int(u.pointLightParams.x);
    for (int i = 0; i < lightCount; i++) {
        float range = pointLights.lights[i].pos.w;
        if (range <= 0.0) continue;
        vec3 toLight = pointLights.lights[i].pos.xyz - fragWorldPos;
        float dist = length(toLight);
        vec3 pl = toLight / max(dist, 1e-4);
        float att = clamp(1.0 - dist / range, 0.0, 1.0);
        att *= att;
        float pdiff = max(dot(n, pl), 0.0);
        light += pointLights.lights[i].color.rgb * pdiff * att;
        vec3 phalf = normalize(pl + viewDir);
        light += pointLights.lights[i].color.rgb * att *
                 pow(max(dot(n, phalf), 0.0), 32.0) * 0.25 * pdiff;
    }

    outColor = vec4(albedo * light, alpha);
}
