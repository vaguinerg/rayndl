// rayndl lights module: lit fragment shader, WGSL twin of
// shaders/lights_lit.frag (WebGPU via SDL_GPU; entrypoint
// "main"). Deliberately simple: ambient + Lambert diffuse + a
// small Blinn specular, ONE unified light type (point / spot /
// directional "sun") in a single storage-buffer loop, up to 4
// of them casting shadows into a 2x2 atlas. No PBR, no normal
// maps, no deferred anything. WGSL is always full precision
// (no mediump), so the GLSL selective-precision declarations
// have no twin; values and math are identical.
// SDL_GPU WGSL convention: fragment samplers/storage live in
// group 2, each sampled texture immediately followed by its
// sampler in SDL bind slot order, then storage buffers with no
// gaps: texture0 (sampler slot 0) = texture binding 0, sampler
// binding 1; shadowMap (sampler slot 1) = texture binding 2,
// sampler binding 3; the readonly lights storage buffer
// (storage slot 0) = binding 4. Fragment uniforms live in
// group 3 binding 0 (one uniform buffer, SDL slot 0).
// texture0 is the material diffuse map, bound by rayndl per draw.
@group(2) @binding(0) var texture0: texture_2d<f32>;
@group(2) @binding(1) var texture0Sampler: sampler;
@group(2) @binding(2) var shadowMap: texture_2d<f32>;
@group(2) @binding(3) var shadowMapSampler: sampler;
// colDiffuse is auto-fed by rayndl on mesh draws. Layout
// matches the GLSL std140 block (eight vec4f, 128 bytes).
struct FragmentUniforms {
    ambient: vec4f,      // rgb: hemisphere sky color * intensity
    viewPos: vec4f,      // xyz: camera position
    lightParams: vec4f,  // x: live light count, y: shadow normal offset,
    // z: directional count (they lead the storage buffer)
    colDiffuse: vec4f,   // material diffuse color * draw tint
    shadowParams: vec4f, // x: atlas texel, y: depth bias, z: atlas cell scale (0.5 = 2x2, 1 = single)
    fogColor: vec4f,     // rgb: fog color, w: density (exponential)
    fogParams: vec4f,    // x: start, y: end, z: mode 0 off / 1 exp / 2 linear
    ambientGround: vec4f, // rgb: hemisphere ground color * intensity
};
@group(3) @binding(0) var<uniform> u: FragmentUniforms;
// Unified lights: readonly storage buffer, dynamic count (the
// live count is u.lightParams.x), the WGSL twin of the GLSL
// std430 SSBO. Each Light is eight vec4f (128 bytes, same
// offsets as std430); the runtime-sized array is declared
// directly, not wrapped in a struct. The module binds it only
// for the lit pass and unbinds it right after, so it cannot
// leak into later scenes.
struct Light {
    pos: vec4f,    // xyz: position, w: range (0 = off, point/spot)
    color: vec4f,  // rgb: color * intensity, w: 1/range
    dir: vec4f,    // xyz: direction it shines (unit), w: cos(outer)
    params: vec4f, // x: cos(inner), y: 1/(cosInner-cosOuter),
                   // z: kind (0 point, 1 spot, 2 directional),
                   // w: shadow atlas slot 0..3, or -1 = no shadow
    shadowMat0: vec4f, // shadow view-projection columns (slot >= 0)
    shadowMat1: vec4f,
    shadowMat2: vec4f,
    shadowMat3: vec4f,
};
@group(2) @binding(4) var<storage, read> lights: array<Light>;
struct FSIn {
    @builtin(position) fragCoord: vec4f,
    @location(0) fragColor: vec4f,
    @location(1) fragTexCoord: vec2f,
    @location(2) fragWorldPos: vec3f,
    @location(3) fragNormal: vec3f,
};

fn shadowFactor(i: i32, n: vec3f, l: vec3f,
                fragWorldPos: vec3f) -> f32 {
    // Shadow clip from the world position offset along the
    // normal (cheap, robust acne protection on mobile GPUs).
    let sp = fragWorldPos + n * u.lightParams.y;
    let clip = lights[i].shadowMat0 * sp.x +
               lights[i].shadowMat1 * sp.y +
               lights[i].shadowMat2 * sp.z +
               lights[i].shadowMat3;
    if (clip.w <= 0.0) {
        return 1.0;
    }
    let p = clip.xyz / clip.w;
    if (p.x < -1.0 || p.x > 1.0 || p.y < -1.0 || p.y > 1.0 ||
        p.z < 0.0 || p.z > 1.0) {
        return 1.0;
    }
    // Atlas quadrant for this slot; render targets sample
    // flipped in rayndl, so v is mirrored inside the quadrant.
    let slot = lights[i].params.w;
    let quad = vec2f(slot % 2.0, floor(slot * 0.5));
    let cell = select(0.5, u.shadowParams.z, u.shadowParams.z > 0.0);
    let uv = (quad + vec2f(p.x * 0.5 + 0.5,
                           1.0 - (p.y * 0.5 + 0.5))) * cell;
    let lo = quad * cell + u.shadowParams.x;
    let hi = quad * cell + cell - u.shadowParams.x;
    let bias = max(u.shadowParams.y * (1.0 - dot(n, l)),
                   u.shadowParams.y * 0.25);
    // 4-tap rotated PCF (Tier-2: was 3x3 = 9 taps). The atlas
    // is bilinear-filtered, so four diagonal taps at 0.75 texel
    // cover the same span with a similar soft edge for less
    // than half the texture reads. Taps clamped inside the
    // quadrant so shadows never bleed between atlas slots.
    // textureSampleLevel with explicit lod 0: sampling inside
    // divergent control flow must not rely on implicit
    // derivatives (broke shadows on Mali; WGSL forbids
    // textureSample there outright).
    var sum = 0.0;
    let o = u.shadowParams.x * 0.75;
    let taps = array<vec2f, 4>(vec2f(-o, -o), vec2f(o, -o),
                               vec2f(-o, o), vec2f(o, o));
    for (var k = 0; k < 4; k++) {
        let tap = clamp(uv + taps[k], lo, hi);
        let stored = textureSampleLevel(shadowMap,
                                        shadowMapSampler,
                                        tap, 0.0).r;
        sum += select(1.0, 0.0, p.z - bias > stored);
    }
    return sum * 0.25;
}

fn pow32(x: f32) -> f32 {
    // pow(x, 32) by squaring: cheaper than the pow instruction
    // on mobile GPUs, same result for x in [0, 1].
    let x2 = x * x;
    let x4 = x2 * x2;
    let x8 = x4 * x4;
    let x16 = x8 * x8;
    return x16 * x16;
}

fn shadeLight(i: i32, directional: bool, n: vec3f,
              viewDir: vec3f, fragWorldPos: vec3f) -> vec3f {
    // One light's contribution. Directional and local lights
    // run in separate loops (directionals lead the storage
    // buffer, count in u.lightParams.z) so neither loop pays
    // the other's branch/distance test per pixel.
    let params = lights[i].params;
    var l: vec3f;
    var att = 1.0;
    if (directional) {
        l = -lights[i].dir.xyz;
    } else {
        let lp = lights[i].pos;
        let range = lp.w;
        if (range <= 0.0) {
            return vec3f(0.0);
        }
        let toLight = lp.xyz - fragWorldPos;
        let dist2 = dot(toLight, toLight);
        if (dist2 > range * range) {
            return vec3f(0.0);
        }
        let dist = sqrt(dist2);
        l = toLight / max(dist, 1e-4);
        var cone = 1.0;
        if (params.z > 0.5) { // spot: cone early-out
            let sd = lights[i].dir;
            let cosTheta = dot(-l, sd.xyz);
            if (cosTheta <= sd.w) {
                return vec3f(0.0);
            }
            let tt = clamp((cosTheta - sd.w) * params.y, 0.0, 1.0);
            cone = tt * tt * (3.0 - 2.0 * tt); // smoothstep
        }
        att = clamp(1.0 - dist * lights[i].color.w, 0.0, 1.0);
        att *= att * cone;
    }
    let diff = dot(n, l);
    if (diff <= 0.0) {
        return vec3f(0.0);
    }
    let strength = diff * att;
    // Shadow gate: below this the PCF result cannot move the
    // pixel by a visible step, so skip the shadow map reads.
    var shadow = 1.0;
    if (params.w >= 0.0 && strength > 0.015) {
        shadow = shadowFactor(i, n, l, fragWorldPos);
    }
    let col = lights[i].color.rgb;
    var result = col * strength * shadow;
    // Specular gate: normalize + pow32 only where the diffuse
    // term is already meaningful.
    if (strength * shadow > 0.02) {
        let halfDir = normalize(l + viewDir);
        result += col * att * shadow *
                  pow32(max(dot(n, halfDir), 0.0)) * 0.25 * diff;
    }
    return result;
}

@fragment
fn main(input: FSIn) -> @location(0) vec4f {
    let tex = textureSample(texture0, texture0Sampler,
                            input.fragTexCoord);
    let albedo = tex.rgb * input.fragColor.rgb * u.colDiffuse.rgb;
    let alpha = tex.a * input.fragColor.a * u.colDiffuse.a;
    let n = normalize(input.fragNormal);
    let viewDir = normalize(u.viewPos.xyz - input.fragWorldPos);
    // Hemisphere ambient: sky color above, ground color
    // below, mixed by the normal's Y (flat ambient is the
    // special case sky == ground).
    var light = mix(u.ambientGround.rgb, u.ambient.rgb,
                    n.y * 0.5 + 0.5);
    let lightCount = i32(u.lightParams.x);
    let dirCount = i32(u.lightParams.z);
    for (var i = 0; i < dirCount; i++) {
        light += shadeLight(i, true, n, viewDir,
                            input.fragWorldPos);
    }
    for (var i = dirCount; i < lightCount; i++) {
        light += shadeLight(i, false, n, viewDir,
                            input.fragWorldPos);
    }
    // 1/255 interleaved-gradient-noise dither: dark spot cones
    // band into visible contour lines on an 8-bit swapchain
    // without it. IGN replaces the old sin() hash (Tier-2):
    // two fracts and a dot, no transcendental per pixel.
    let ign = fract(52.9829189 * fract(dot(input.fragCoord.xy,
        vec2f(0.06711056, 0.00583715))));
    var lit = albedo * light;
    if (u.fogParams.z > 0.5) {
        // Fog: mix toward fogColor by camera distance.
        let dist = length(input.fragWorldPos - u.viewPos.xyz);
        var f: f32;
        if (u.fogParams.z < 1.5) {
            f = 1.0 - exp(-u.fogColor.w * dist);
        } else {
            f = clamp((dist - u.fogParams.x) /
                      max(u.fogParams.y - u.fogParams.x, 0.001),
                      0.0, 1.0);
        }
        lit = mix(lit, u.fogColor.rgb, f);
    }
    return vec4f(lit + ign / 255.0, alpha);
}
