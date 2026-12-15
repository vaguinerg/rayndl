#include <metal_stdlib>
using namespace metal;
// rayndl lights module: lit fragment shader, Metal version of
// shaders/lights_lit.frag (same uniforms, samplers and math;
// see src/rayndl/lights.nim). Deliberately simple: ambient +
// Lambert diffuse + a small Blinn specular, one shadowed
// directional "sun" and point lights (dynamic storage buffer) without shadows.
struct FSIn {
    float4 pos [[position]];
    float4 color;
    float2 uv;
    float3 worldPos;
    float3 normal;
    float4 lightClip;
};
struct RayndlUniforms {
    float4 ambient;      // rgb: ambient color * intensity
    float4 sunDir;       // xyz: direction TO the sun, w: shadows on
    float4 sunColor;     // rgb: sun color * intensity
    float4 viewPos;      // xyz: camera position
    float4 pointLightParams; // x: live point light count
    float4 colDiffuse;   // material diffuse color * draw tint
    float4 shadowParams; // x: shadow texel size, y: depth bias
};
// Point lights in a storage buffer: SDL_GPU MSL order is
// uniform buffers first, then storage buffers, so the uniform
// block is [[buffer(0)]] and this is [[buffer(1)]].
struct PointLight {
    float4 position; // xyz: position, w: range (0 = off)
    float4 color;    // rgb: color * intensity
};
fragment float4 main0(FSIn in [[stage_in]],
                      texture2d<float> texture0Tex [[texture(0)]],
                      sampler texture0Smp [[sampler(0)]],
                      texture2d<float> shadowMapTex [[texture(1)]],
                      sampler shadowMapSmp [[sampler(1)]],
                      constant RayndlUniforms &u [[buffer(0)]],
                      device const PointLight *pointLights [[buffer(1)]]) {
    float4 tex = texture0Tex.sample(texture0Smp, in.uv);
    float3 albedo = tex.rgb * in.color.rgb * u.colDiffuse.rgb;
    float alpha = tex.a * in.color.a * u.colDiffuse.a;
    float3 n = normalize(in.normal);
    float3 viewDir = normalize(u.viewPos.xyz - in.worldPos);

    float3 light = u.ambient.rgb;

    // Sun (directional, shadowed).
    float3 l = normalize(u.sunDir.xyz);
    float diff = max(dot(n, l), 0.0);
    float shadow = 1.0;
    if (u.sunDir.w >= 0.5) {
        float3 p = in.lightClip.xyz / in.lightClip.w;
        if (p.x >= -1.0 && p.x <= 1.0 && p.y >= -1.0 && p.y <= 1.0 &&
            p.z >= 0.0 && p.z <= 1.0) {
            float2 uv = p.xy * 0.5 + 0.5;
            uv.y = 1.0 - uv.y; // render targets sample flipped in rayndl
            float bias = max(u.shadowParams.y * (1.0 - dot(n, l)),
                             u.shadowParams.y * 0.25);
            // 3x3 PCF with explicit lod 0, like the GLSL version.
            float sum = 0.0;
            for (int y = -1; y <= 1; y++) {
                for (int x = -1; x <= 1; x++) {
                    float2 tap = uv + float2(float(x), float(y)) *
                                 u.shadowParams.x;
                    float stored = shadowMapTex.sample(
                        shadowMapSmp, tap, level(0.0)).r;
                    sum += (p.z - bias > stored) ? 0.0 : 1.0;
                }
            }
            shadow = sum / 9.0;
        }
    }
    light += u.sunColor.rgb * diff * shadow;
    float3 halfDir = normalize(l + viewDir);
    light += u.sunColor.rgb * shadow *
             pow(max(dot(n, halfDir), 0.0), 32.0) * 0.25 * diff;

    // Point lights (no shadows, quadratic falloff to range).
    int lightCount = int(u.pointLightParams.x);
    for (int i = 0; i < lightCount; i++) {
        float range = pointLights[i].position.w;
        if (range <= 0.0) continue;
        float3 toLight = pointLights[i].position.xyz - in.worldPos;
        float dist = length(toLight);
        float3 pl = toLight / max(dist, 1e-4);
        float att = clamp(1.0 - dist / range, 0.0, 1.0);
        att *= att;
        float pdiff = max(dot(n, pl), 0.0);
        light += pointLights[i].color.rgb * pdiff * att;
        float3 phalf = normalize(pl + viewDir);
        light += pointLights[i].color.rgb * att *
                 pow(max(dot(n, phalf), 0.0), 32.0) * 0.25 * pdiff;
    }

    return float4(albedo * light, alpha);
}
