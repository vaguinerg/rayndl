// Instanced 2D quad fragment shader, WGSL twin of
// shaders/rayndl_quad.frag (WebGPU via SDL_GPU; entrypoint
// "main").
// SDL_GPU WGSL convention: fragment samplers live in group 2,
// each sampled texture immediately followed by its sampler, in
// SDL bind slot order: slot 0 = texture binding 0, sampler
// binding 1. No uniforms.
// Unlike the GLSL original there are no early returns and the
// texture is sampled unconditionally: WGSL requires
// textureSample and fwidth to run in uniform control flow, and
// vParams (the kind selector) is a varying. The extra sample
// for the SDF kinds is discarded; results are identical.
@group(2) @binding(0) var uTex: texture_2d<f32>;
@group(2) @binding(1) var uSampler: sampler;
struct FSIn {
    @location(0) vColor: vec4f,
    @location(1) vUV: vec2f,
    @location(2) vLocal: vec2f,
    @location(3) vParams: vec4f,
};
// kind: 0 color, 1 texture, 2 alpha texture, 3 circle/ellipse,
// 4 ring (a = inner/outer), 5 rounded rect (a = radius/height)
@fragment
fn main(input: FSIn) -> @location(0) vec4f {
    let tex = textureSample(uTex, uSampler, input.vUV);
    let kind = i32(input.vParams.x + 0.5);
    let aspect = max(input.vParams.w, 0.001);
    let p = vec2f((input.vLocal.x - 0.5) * aspect,
                  input.vLocal.y - 0.5);
    var d: f32;
    if (kind == 3) {
        d = length(p) - 0.5;
    } else if (kind == 4) {
        let r = length(p);
        d = max(r - 0.5, input.vParams.y * 0.5 - r);
    } else {
        let halfSize = vec2f(0.5 * aspect, 0.5);
        let rad = clamp(input.vParams.y, 0.0, 0.5);
        let q = abs(p) - (halfSize - rad);
        d = length(max(q, vec2f(0.0))) +
            min(max(q.x, q.y), 0.0) - rad;
    }
    let aa = max(fwidth(d), 0.001);
    let alpha = 1.0 - smoothstep(-aa, aa, d);
    var outColor = vec4f(input.vColor.rgb, input.vColor.a * alpha);
    if (kind == 0) {
        outColor = input.vColor;
    } else if (kind == 1) {
        outColor = input.vColor * tex;
    } else if (kind == 2) {
        outColor = vec4f(input.vColor.rgb, input.vColor.a * tex.r);
    }
    return outColor;
}
