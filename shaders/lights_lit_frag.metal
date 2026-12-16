#include <metal_stdlib>
using namespace metal;
// rayndl lights module: lit fragment shader, Metal version of
// shaders/lights_lit.frag (same uniforms, samplers and math;
// see src/rayndl/lights.nim). Deliberately simple: ambient +
// Lambert diffuse + a small Blinn specular, one shadowed
// directional "sun" and dynamic point lights (storage buffer)
// without shadows. Selective precision like the GLSL version:
// world position and shadow clip float, color/normal/light half.
struct FSIn {
    float4 pos [[position]];
    half4 color;
    half2 uv;
    float3 worldPos;
    half3 normal;
    float3 lightClip;
};
struct RayndlUniforms {
    float4 ambient;      // rgb: ambient color * intensity
    float4 sunDir;       // xyz: direction TO the sun (unit), w: shadows on
    float4 sunColor;     // rgb: sun color * intensity
    float4 viewPos;      // xyz: camera position
    float4 pointLightParams; // x: live point light count
    float4 colDiffuse;   // material diffuse color * draw tint
    float4 shadowParams; // x: shadow texel size, y: depth bias
};
struct PointLight {
    float4 pos;   // xyz: position, w: range (0 = off)
    float4 color; // rgb: color * intensity, w: 1/range
};
static half pow32(half x) {
    half x2 = x * x;
    half x4 = x2 * x2;
    half x8 = x4 * x4;
    half x16 = x8 * x8;
    return x16 * x16;
}
fragment float4 main0(FSIn in [[stage_in]],
                      texture2d<float> texture0Tex [[texture(0)]],
                      sampler texture0Smp [[sampler(0)]],
                      texture2d<float> shadowMapTex [[texture(1)]],
                      sampler shadowMapSmp [[sampler(1)]],
                      constant RayndlUniforms &u [[buffer(0)]],
                      device const PointLight *pointLights [[buffer(1)]]) {
    half4 tex = half4(texture0Tex.sample(texture0Smp, float2(in.uv)));
    half3 albedo = tex.rgb * in.color.rgb * half3(u.colDiffuse.rgb);
    half alpha = tex.a * in.color.a * half(u.colDiffuse.a);
    half3 n = normalize(in.normal);
    half3 viewDir = normalize(half3(u.viewPos.xyz - in.worldPos));

    half3 light = half3(u.ambient.rgb);

    // Sun (directional, shadowed), gated on diffuse > 0.
    half3 l = half3(u.sunDir.xyz);
    half diff = dot(n, l);
    if (diff > 0.0h) {
        half shadow = 1.0h;
        if (u.sunDir.w >= 0.5) {
            float3 p = in.lightClip; // ortho: w is always 1
            if (p.x >= -1.0 && p.x <= 1.0 && p.y >= -1.0 &&
                p.y <= 1.0 && p.z >= 0.0 && p.z <= 1.0) {
                float2 uv = p.xy * 0.5 + 0.5;
                uv.y = 1.0 - uv.y; // render targets sample flipped
                float bias = max(u.shadowParams.y *
                                 (1.0 - float(dot(n, l))),
                                 u.shadowParams.y * 0.25);
                half sum = 0.0h;
                for (int y = -1; y <= 1; y++) {
                    for (int x = -1; x <= 1; x++) {
                        float2 tap = uv + float2(float(x), float(y)) *
                                     u.shadowParams.x;
                        float stored = shadowMapTex.sample(
                            shadowMapSmp, tap, level(0.0)).r;
                        sum += (p.z - bias > stored) ? 0.0h : 1.0h;
                    }
                }
                shadow = sum / 9.0h;
            }
        }
        light += half3(u.sunColor.rgb) * diff * shadow;
        half3 halfDir = normalize(l + viewDir);
        light += half3(u.sunColor.rgb) * shadow *
                 pow32(max(dot(n, halfDir), 0.0h)) * 0.25h * diff;
    }

    // Point lights, early-out on squared distance.
    int lightCount = int(u.pointLightParams.x);
    for (int i = 0; i < lightCount; i++) {
        float4 lp = pointLights[i].pos;
        float range = lp.w;
        if (range <= 0.0) continue;
        float3 toLight = lp.xyz - in.worldPos;
        float dist2 = dot(toLight, toLight);
        if (dist2 > range * range) continue;
        float dist = sqrt(dist2);
        half3 pl = half3(toLight / max(dist, 1e-4));
        half pdiff = dot(n, pl);
        if (pdiff <= 0.0h) continue;
        float4 lc = pointLights[i].color;
        half att = clamp(half(1.0 - dist * lc.w), 0.0h, 1.0h);
        att *= att;
        half3 col = half3(lc.rgb);
        light += col * pdiff * att;
        half3 phalf = normalize(pl + viewDir);
        light += col * att *
                 pow32(max(dot(n, phalf), 0.0h)) * 0.25h * pdiff;
    }

    return float4(float3(albedo * light), float(alpha));
}
