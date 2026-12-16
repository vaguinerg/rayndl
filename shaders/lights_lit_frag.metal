#include <metal_stdlib>
using namespace metal;
// rayndl lights module: lit fragment shader, Metal version of
// shaders/lights_lit.frag (same uniforms, samplers and math;
// see src/rayndl/lights.nim). ONE unified light type (point /
// spot / directional "sun") in a single storage buffer loop,
// up to 4 casting shadows into a 2x2 atlas. Selective
// precision like GLSL: world position/shadow clip float,
// color/normal/light half.
struct FSIn {
    float4 pos [[position]];
    half4 color;
    half2 uv;
    float3 worldPos;
    half3 normal;
};
struct RayndlUniforms {
    float4 ambient;
    float4 viewPos;
    float4 lightParams;  // x: count, y: shadow normal offset
    float4 colDiffuse;
    float4 shadowParams; // x: atlas texel, y: depth bias
};
struct Light {
    float4 pos;    // xyz position, w range (0 = off point/spot)
    float4 color;  // rgb color*intensity, w 1/range
    float4 dir;    // xyz shine direction, w cos(outer)
    float4 params; // x cos(inner), y 1/(cosInner-cosOuter),
                   // z kind 0/1/2, w shadow slot 0..3 or -1
    float4 shadowMat0;
    float4 shadowMat1;
    float4 shadowMat2;
    float4 shadowMat3;
};
static half pow32(half x) {
    half x2 = x * x; half x4 = x2 * x2;
    half x8 = x4 * x4; half x16 = x8 * x8;
    return x16 * x16;
}
static half shadowFactor(device const Light *lights, int i,
                         float3 worldPos, half3 n, half3 l,
                         texture2d<float> shadowMapTex,
                         sampler shadowMapSmp,
                         constant RayndlUniforms &u) {
    float3 sp = worldPos + float3(n) * u.lightParams.y;
    float4 clip = lights[i].shadowMat0 * sp.x +
                  lights[i].shadowMat1 * sp.y +
                  lights[i].shadowMat2 * sp.z +
                  lights[i].shadowMat3;
    if (clip.w <= 0.0) return 1.0h;
    float3 p = clip.xyz / clip.w;
    if (p.x < -1.0 || p.x > 1.0 || p.y < -1.0 || p.y > 1.0 ||
        p.z < 0.0 || p.z > 1.0) return 1.0h;
    float slot = lights[i].params.w;
    float2 quad = float2(fmod(slot, 2.0), floor(slot * 0.5));
    float2 uv = (quad + float2(p.x * 0.5 + 0.5,
                               1.0 - (p.y * 0.5 + 0.5))) * 0.5;
    float2 lo = quad * 0.5 + u.shadowParams.x;
    float2 hi = quad * 0.5 + 0.5 - u.shadowParams.x;
    float bias = max(u.shadowParams.y * (1.0 - float(dot(n, l))),
                     u.shadowParams.y * 0.25);
    half sum = 0.0h;
    for (int y = -1; y <= 1; y++)
        for (int x = -1; x <= 1; x++) {
            float2 tap = clamp(uv + float2(float(x), float(y)) *
                               u.shadowParams.x, lo, hi);
            float stored = shadowMapTex.sample(
                shadowMapSmp, tap, level(0.0)).r;
            sum += (p.z - bias > stored) ? 0.0h : 1.0h;
        }
    return sum / 9.0h;
}
fragment float4 main0(FSIn in [[stage_in]],
                      texture2d<float> texture0Tex [[texture(0)]],
                      sampler texture0Smp [[sampler(0)]],
                      texture2d<float> shadowMapTex [[texture(1)]],
                      sampler shadowMapSmp [[sampler(1)]],
                      constant RayndlUniforms &u [[buffer(0)]],
                      device const Light *lights [[buffer(1)]]) {
    half4 tex = half4(texture0Tex.sample(texture0Smp, float2(in.uv)));
    half3 albedo = tex.rgb * in.color.rgb * half3(u.colDiffuse.rgb);
    half alpha = tex.a * in.color.a * half(u.colDiffuse.a);
    half3 n = normalize(in.normal);
    half3 viewDir = normalize(half3(u.viewPos.xyz - in.worldPos));
    half3 light = half3(u.ambient.rgb);
    int lightCount = int(u.lightParams.x);
    for (int i = 0; i < lightCount; i++) {
        float4 params = lights[i].params;
        float kind = params.z;
        half3 l;
        half att = 1.0h;
        if (kind > 1.5) {
            l = -half3(lights[i].dir.xyz);
        } else {
            float4 lp = lights[i].pos;
            float range = lp.w;
            if (range <= 0.0) continue;
            float3 toLight = lp.xyz - in.worldPos;
            float dist2 = dot(toLight, toLight);
            if (dist2 > range * range) continue;
            float dist = sqrt(dist2);
            l = half3(toLight / max(dist, 1e-4));
            half cone = 1.0h;
            if (kind > 0.5) {
                float4 sd = lights[i].dir;
                half cosTheta = dot(-l, half3(sd.xyz));
                if (cosTheta <= half(sd.w)) continue;
                half t = clamp((cosTheta - half(sd.w)) *
                               half(params.y), 0.0h, 1.0h);
                cone = t * t * (3.0h - 2.0h * t);
            }
            att = clamp(half(1.0 - dist * lights[i].color.w),
                        0.0h, 1.0h);
            att *= att * cone;
        }
        half diff = dot(n, l);
        if (diff <= 0.0h) continue;
        half shadow = 1.0h;
        if (params.w >= 0.0)
            shadow = shadowFactor(lights, i, in.worldPos, n, l,
                                  shadowMapTex, shadowMapSmp, u);
        half3 col = half3(lights[i].color.rgb);
        light += col * diff * att * shadow;
        half3 halfDir = normalize(l + viewDir);
        light += col * att * shadow *
                 pow32(max(dot(n, halfDir), 0.0h)) * 0.25h * diff;
    }
    // 1/255 hash dither against cone banding (see GLSL).
    float dither = fract(sin(dot(in.pos.xy,
        float2(12.9898, 78.233))) * 43758.5453) / 255.0;
    return float4(float3(albedo * light) + dither,
                  float(alpha));
}
