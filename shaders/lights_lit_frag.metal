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
    float4 ambient;      // hemisphere sky color * intensity
    float4 viewPos;
    float4 lightParams;  // x: count, y: shadow normal offset, z: dir count
    float4 colDiffuse;
    float4 shadowParams; // x: atlas texel, y: depth bias, z: atlas cell scale
    float4 fogColor;     // rgb: fog color, w: density (exponential)
    float4 fogParams;    // x: start, y: end, z: mode 0 off / 1 exp / 2 linear
    float4 ambientGround; // hemisphere ground color * intensity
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
    float cell = u.shadowParams.z > 0.0 ? u.shadowParams.z : 0.5;
    float2 uv = (quad + float2(p.x * 0.5 + 0.5,
                               1.0 - (p.y * 0.5 + 0.5))) * cell;
    float2 lo = quad * cell + u.shadowParams.x;
    float2 hi = quad * cell + cell - u.shadowParams.x;
    float bias = max(u.shadowParams.y * (1.0 - float(dot(n, l))),
                     u.shadowParams.y * 0.25);
    // 4-tap rotated PCF (Tier-2, see GLSL).
    half sum = 0.0h;
    float o = u.shadowParams.x * 0.75;
    float2 taps[4] = {float2(-o, -o), float2(o, -o),
                      float2(-o, o), float2(o, o)};
    for (int k = 0; k < 4; k++) {
        float2 tap = clamp(uv + taps[k], lo, hi);
        float stored = shadowMapTex.sample(
            shadowMapSmp, tap, level(0.0)).r;
        sum += (p.z - bias > stored) ? 0.0h : 1.0h;
    }
    return sum * 0.25h;
}
static half3 shadeLight(device const Light *lights, int i,
                        bool directional, float3 worldPos,
                        half3 n, half3 viewDir,
                        texture2d<float> shadowMapTex,
                        sampler shadowMapSmp,
                        constant RayndlUniforms &u) {
    // Split directional/local loops (see GLSL).
    float4 params = lights[i].params;
    half3 l;
    half att = 1.0h;
    if (directional) {
        l = -half3(lights[i].dir.xyz);
    } else {
        float4 lp = lights[i].pos;
        float range = lp.w;
        if (range <= 0.0) return half3(0.0h);
        float3 toLight = lp.xyz - worldPos;
        float dist2 = dot(toLight, toLight);
        if (dist2 > range * range) return half3(0.0h);
        float dist = sqrt(dist2);
        l = half3(toLight / max(dist, 1e-4));
        half cone = 1.0h;
        if (params.z > 0.5) {
            float4 sd = lights[i].dir;
            half cosTheta = dot(-l, half3(sd.xyz));
            if (cosTheta <= half(sd.w)) return half3(0.0h);
            half tt = clamp((cosTheta - half(sd.w)) *
                            half(params.y), 0.0h, 1.0h);
            cone = tt * tt * (3.0h - 2.0h * tt);
        }
        att = clamp(half(1.0 - dist * lights[i].color.w),
                    0.0h, 1.0h);
        att *= att * cone;
    }
    half diff = dot(n, l);
    if (diff <= 0.0h) return half3(0.0h);
    half strength = diff * att;
    half shadow = 1.0h;
    if (params.w >= 0.0 && strength > 0.015h)
        shadow = shadowFactor(lights, i, worldPos, n, l,
                              shadowMapTex, shadowMapSmp, u);
    half3 col = half3(lights[i].color.rgb);
    half3 result = col * strength * shadow;
    if (strength * shadow > 0.02h) {
        half3 halfDir = normalize(l + viewDir);
        result += col * att * shadow *
                  pow32(max(dot(n, halfDir), 0.0h)) * 0.25h * diff;
    }
    return result;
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
    // Hemisphere ambient (see GLSL): mix by normal Y.
    half3 light = mix(half3(u.ambientGround.rgb),
                      half3(u.ambient.rgb),
                      n.y * 0.5h + 0.5h);
    int lightCount = int(u.lightParams.x);
    int dirCount = int(u.lightParams.z);
    for (int i = 0; i < dirCount; i++)
        light += shadeLight(lights, i, true, in.worldPos, n,
                            viewDir, shadowMapTex, shadowMapSmp, u);
    for (int i = dirCount; i < lightCount; i++)
        light += shadeLight(lights, i, false, in.worldPos, n,
                            viewDir, shadowMapTex, shadowMapSmp, u);
    // 1/255 interleaved-gradient-noise dither (see GLSL).
    float ign = fract(52.9829189 * fract(dot(in.pos.xy,
        float2(0.06711056, 0.00583715))));
    half3 lit = albedo * light;
    if (u.fogParams.z > 0.5) {
        float dist = length(in.worldPos - u.viewPos.xyz);
        half f;
        if (u.fogParams.z < 1.5)
            f = half(1.0 - exp(-u.fogColor.w * dist));
        else
            f = half(clamp((dist - u.fogParams.x) /
                           max(u.fogParams.y - u.fogParams.x,
                               0.001), 0.0, 1.0));
        lit = mix(lit, half3(u.fogColor.rgb), f);
    }
    return float4(float3(lit) + ign / 255.0, float(alpha));
}
