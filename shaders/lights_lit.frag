#version 450
// Embedded precompiled SPIR-V (tools/build_lights_shaders.sh,
// glslc from NDK r27c, plain SPIR-V 1.0 like every other rayndl
// shader). Unified lights live in a readonly SSBO (below), so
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
// rayndl lights module: lit fragment shader. Deliberately
// simple: ambient + Lambert diffuse + a small Blinn specular,
// ONE unified light type (point / spot / directional "sun")
// in a single SSBO loop, up to 4 of them casting shadows into
// a 2x2 atlas. No PBR, no normal maps, no deferred anything.
layout(location = 0) in mediump vec4 fragColor;
layout(location = 1) in mediump vec2 fragTexCoord;
layout(location = 2) in highp vec3 fragWorldPos;
layout(location = 3) in mediump vec3 fragNormal;
layout(location = 0) out vec4 outColor;
// SDL_GPU: fragment samplers live in descriptor set 2 (Vulkan).
// texture0 is the material diffuse map, bound by rayndl per draw.
layout(set = 2, binding = 0) uniform sampler2D texture0;
layout(set = 2, binding = 1) uniform sampler2D shadowMap;
// SDL_GPU: fragment uniforms live in descriptor set 3 (Vulkan).
// colDiffuse is auto-fed by rayndl on mesh draws.
layout(set = 3, binding = 0) uniform FragmentUniforms {
    vec4 ambient;      // rgb: hemisphere sky color * intensity
    vec4 viewPos;      // xyz: camera position
    vec4 lightParams;  // x: live light count, y: shadow normal offset,
    // z: directional count (they lead the SSBO)
    vec4 colDiffuse;   // material diffuse color * draw tint
    vec4 shadowParams; // x: atlas texel, y: depth bias, z: atlas cell scale (0.5 = 2x2, 1 = single)
    vec4 fogColor;     // rgb: fog color, w: density (exponential)
    vec4 fogParams;    // x: start, y: end, z: mode 0 off / 1 exp / 2 linear
    vec4 ambientGround; // rgb: hemisphere ground color * intensity
} u;
// Unified lights: readonly SSBO, std430, dynamic count (the
// live count is u.lightParams.x). SDL_GPU fragment descriptor
// set 2 order is samplers first, then storage buffers, with no
// gaps: texture0 = 0, shadowMap = 1, this buffer = 2. The
// module binds it only for the lit pass and unbinds it right
// after, so it cannot leak into later scenes.
struct Light {
    vec4 pos;    // xyz: position, w: range (0 = off, point/spot)
    vec4 color;  // rgb: color * intensity, w: 1/range
    vec4 dir;    // xyz: direction it shines (unit), w: cos(outer)
    vec4 params; // x: cos(inner), y: 1/(cosInner-cosOuter),
                 // z: kind (0 point, 1 spot, 2 directional),
                 // w: shadow atlas slot 0..3, or -1 = no shadow
    vec4 shadowMat0; // shadow view-projection columns (slot >= 0)
    vec4 shadowMat1;
    vec4 shadowMat2;
    vec4 shadowMat3;
};
layout(std430, set = 2, binding = 2) readonly buffer Lights {
    Light lights[];
} lights;

mediump float shadowFactor(int i, mediump vec3 n, mediump vec3 l) {
    // Shadow clip from the world position offset along the
    // normal (cheap, robust acne protection on mobile GPUs).
    highp vec3 sp = fragWorldPos + vec3(n) * u.lightParams.y;
    highp vec4 clip = lights.lights[i].shadowMat0 * sp.x + lights.lights[i].shadowMat1 * sp.y +
                      lights.lights[i].shadowMat2 * sp.z + lights.lights[i].shadowMat3;
    if (clip.w <= 0.0) return 1.0;
    highp vec3 p = clip.xyz / clip.w;
    if (p.x < -1.0 || p.x > 1.0 || p.y < -1.0 || p.y > 1.0 ||
        p.z < 0.0 || p.z > 1.0) return 1.0;
    // Atlas quadrant for this slot; render targets sample
    // flipped in rayndl, so v is mirrored inside the quadrant.
    float slot = lights.lights[i].params.w;
    vec2 quad = vec2(mod(slot, 2.0), floor(slot * 0.5));
    float cell = u.shadowParams.z > 0.0 ? u.shadowParams.z : 0.5;
    vec2 uv = (quad + vec2(p.x * 0.5 + 0.5,
                           1.0 - (p.y * 0.5 + 0.5))) * cell;
    vec2 lo = quad * cell + u.shadowParams.x;
    vec2 hi = quad * cell + cell - u.shadowParams.x;
    float bias = max(u.shadowParams.y * (1.0 - dot(n, l)),
                     u.shadowParams.y * 0.25);
    // 4-tap rotated PCF (Tier-2: was 3x3 = 9 taps). The atlas
    // is bilinear-filtered, so four diagonal taps at 0.75 texel
    // cover the same span with a similar soft edge for less
    // than half the texture reads. Taps clamped inside the
    // quadrant so shadows never bleed between atlas slots.
    // textureLod with explicit lod 0: sampling inside divergent
    // control flow must not rely on implicit derivatives
    // (broke shadows on Mali).
    mediump float sum = 0.0;
    float o = u.shadowParams.x * 0.75;
    vec2 taps[4] = vec2[](vec2(-o, -o), vec2(o, -o),
                          vec2(-o, o), vec2(o, o));
    for (int k = 0; k < 4; k++) {
        vec2 tap = clamp(uv + taps[k], lo, hi);
        float stored = textureLod(shadowMap, tap, 0.0).r;
        sum += (p.z - bias > stored) ? 0.0 : 1.0;
    }
    return sum * 0.25;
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

mediump vec3 shadeLight(int i, bool directional,
                        mediump vec3 n, mediump vec3 viewDir) {
    // One light's contribution. Directional and local lights
    // run in separate loops (directionals lead the SSBO, count
    // in u.lightParams.z) so neither loop pays the other's
    // branch/distance test per pixel.
    highp vec4 params = lights.lights[i].params;
    mediump vec3 l;
    mediump float att = 1.0;
    if (directional) {
        l = -vec3(lights.lights[i].dir.xyz);
    } else {
        highp vec4 lp = lights.lights[i].pos;
        float range = lp.w;
        if (range <= 0.0) return vec3(0.0);
        highp vec3 toLight = lp.xyz - fragWorldPos;
        float dist2 = dot(toLight, toLight);
        if (dist2 > range * range) return vec3(0.0);
        float dist = sqrt(dist2);
        l = vec3(toLight / max(dist, 1e-4));
        mediump float cone = 1.0;
        if (params.z > 0.5) { // spot: cone early-out
            highp vec4 sd = lights.lights[i].dir;
            mediump float cosTheta = dot(-l, vec3(sd.xyz));
            if (cosTheta <= sd.w) return vec3(0.0);
            mediump float tt = clamp(
                (cosTheta - sd.w) * params.y, 0.0, 1.0);
            cone = tt * tt * (3.0 - 2.0 * tt); // smoothstep
        }
        att = clamp(1.0 - dist * lights.lights[i].color.w, 0.0, 1.0);
        att *= att * cone;
    }
    mediump float diff = dot(n, l);
    if (diff <= 0.0) return vec3(0.0);
    mediump float strength = diff * att;
    // Shadow gate: below this the PCF result cannot move the
    // pixel by a visible step, so skip the shadow map reads.
    mediump float shadow = 1.0;
    if (params.w >= 0.0 && strength > 0.015)
        shadow = shadowFactor(i, n, l);
    mediump vec3 col = vec3(lights.lights[i].color.rgb);
    mediump vec3 result = col * strength * shadow;
    // Specular gate: normalize + pow32 only where the diffuse
    // term is already meaningful.
    if (strength * shadow > 0.02) {
        mediump vec3 halfDir = normalize(l + viewDir);
        result += col * att * shadow *
                  pow32(max(dot(n, halfDir), 0.0)) * 0.25 * diff;
    }
    return result;
}

void main() {
    mediump vec4 tex = texture(texture0, fragTexCoord);
    mediump vec3 albedo = tex.rgb * fragColor.rgb * u.colDiffuse.rgb;
    mediump float alpha = tex.a * fragColor.a * u.colDiffuse.a;
    mediump vec3 n = normalize(fragNormal);
    mediump vec3 viewDir = normalize(
        vec3(u.viewPos.xyz - fragWorldPos));
    // Hemisphere ambient: sky color above, ground color
    // below, mixed by the normal's Y (flat ambient is the
    // special case sky == ground).
    mediump vec3 light = mix(vec3(u.ambientGround.rgb),
                             vec3(u.ambient.rgb),
                             n.y * 0.5 + 0.5);
    int lightCount = int(u.lightParams.x);
    int dirCount = int(u.lightParams.z);
    for (int i = 0; i < dirCount; i++)
        light += shadeLight(i, true, n, viewDir);
    for (int i = dirCount; i < lightCount; i++)
        light += shadeLight(i, false, n, viewDir);
    // 1/255 interleaved-gradient-noise dither: dark spot cones
    // band into visible contour lines on an 8-bit swapchain
    // without it. IGN replaces the old sin() hash (Tier-2):
    // two fracts and a dot, no transcendental per pixel.
    float ign = fract(52.9829189 * fract(dot(gl_FragCoord.xy,
        vec2(0.06711056, 0.00583715))));
    mediump vec3 lit = albedo * light;
    if (u.fogParams.z > 0.5) {
        // Fog: mix toward fogColor by camera distance. The
        // distance stays highp (world positions do); the
        // factor and mix are bounded, so mediump is fine.
        highp float dist = length(fragWorldPos - u.viewPos.xyz);
        mediump float f;
        if (u.fogParams.z < 1.5)
            f = 1.0 - exp(-u.fogColor.w * dist);
        else
            f = clamp((dist - u.fogParams.x) /
                      max(u.fogParams.y - u.fogParams.x, 0.001),
                      0.0, 1.0);
        lit = mix(lit, vec3(u.fogColor.rgb), f);
    }
    outColor = vec4(lit + ign / 255.0, alpha);
}
