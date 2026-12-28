// rayndl static-mesh vertex shader family, WGSL twin of
// shaders/rayndl_static.vert (WebGPU via SDL_GPU; entrypoint
// "main"). Like the .metal/.hlsl twins this file is a template:
// tools/build_shaders.sh resolves the INSTANCED /
// SKINNED ifdef blocks (WGSL has no preprocessor) and embeds
// the four variants (static / instanced / skinned /
// instanced+skinned) as separate strings; do not feed this
// template itself to SDL.
//   static             persistent buffers, one draw transform
//   instanced          + per-instance mat4 attribute (locations
//                      9..12, instance-rate buffer slot 1); the
//                      mvp uniform is proj*view and each instance
//                      matrix is the full model transform
//   skinned            + GPU skinning from the full 48-byte layout
//                      (bone ids/weights at locations 7/8) and the
//                      boneMatrices uniform array (128 bones max;
//                      meshes with more bones keep CPU skinning)
//   instanced+skinned  both
// Geometry lives in persistent GPU buffers (UploadMesh) in the
// slim indexed StaticVert format (float3 position, snorm8x4
// packed normal, float2 uv, unorm8x4 color; 32 bytes/vertex, or
// the 48-byte full layout when skinned), so the transform happens
// here instead of on the CPU. Lighting matches models.nim's CPU
// path exactly: ambient 0.45 + diffuse 0.55 * max(dot(n,
// lightDir), 0), with a zero normal shading ambient-only
// (guarded normalize below). params.x = 1 selects that lighting
// plus the colDiffuse multiply (default material); params.x = 0
// is the passthrough for fragment-only custom shaders (raw
// vertex color/uv, exactly what the CPU batch path fed the
// default vertex shader; the fragment shader does its own
// lighting / colDiffuse handling).
// SDL_GPU WGSL convention: vertex uniforms live in group 1
// binding 0 (one uniform buffer, SDL slot 0). No samplers, no
// storage buffers. The uniform struct layout matches the GLSL
// std140 block (mat4 columns at 16-byte stride; boneMatrices
// at offset 160, 128 * 64 bytes).
struct VSIn {
    @location(1) inColor: vec4f,
    @location(2) inUV: vec2f,
    @location(4) inModelPos: vec3f,
    @location(5) inNormal: vec4f,
#ifdef SKINNED
    @location(7) inBoneIds: vec4f,
    @location(8) inBoneWeights: vec4f,
#endif
#ifdef INSTANCED
    @location(9) inInst0: vec4f,
    @location(10) inInst1: vec4f,
    @location(11) inInst2: vec4f,
    @location(12) inInst3: vec4f,
    @location(13) inInstColor: vec4f,
#endif
};
struct VSOut {
    @builtin(position) pos: vec4f,
    @location(0) vColor: vec4f,
    @location(1) vUV: vec2f,
};
struct StaticUniforms {
    mvp: mat4x4f,
    matModel: mat4x4f,
    colDiffuse: vec4f,
    params: vec4f, // x: 1 = CPU-style lighting, 0 = passthrough
#ifdef SKINNED
    boneMatrices: array<mat4x4f, 128>,
#endif
};
@group(1) @binding(0) var<uniform> u: StaticUniforms;
@vertex
fn main(input: VSIn) -> VSOut {
    var out: VSOut;
    var pos = input.inModelPos;
    var nor = input.inNormal.xyz;
#ifdef SKINNED
    // Bone ids arrive as unorm8 (id / 255); unscale to exact ints.
    // The weighted sum matches models.nim's CPU skinning, including
    // partial weights (sum != 1) and the zero-total-weight case,
    // which keeps the bind pose. Unused bone slots are zero
    // matrices, so an out-of-range id contributes nothing, exactly
    // like the CPU path skipping it. Ids are clamped to the array
    // bound: valid meshes stay under 128 bones (more keep CPU
    // skinning), and WebGPU robust access would otherwise be
    // implementation-defined for an out-of-range index.
    let w = input.inBoneWeights;
    let totalWeight = w.x + w.y + w.z + w.w;
    if (totalWeight > 1e-6) {
        let skin =
            w.x * u.boneMatrices[min(i32(input.inBoneIds.x * 255.0 + 0.5), 127)] +
            w.y * u.boneMatrices[min(i32(input.inBoneIds.y * 255.0 + 0.5), 127)] +
            w.z * u.boneMatrices[min(i32(input.inBoneIds.z * 255.0 + 0.5), 127)] +
            w.w * u.boneMatrices[min(i32(input.inBoneIds.w * 255.0 + 0.5), 127)];
        pos = (skin * vec4f(pos, 1.0)).xyz;
        nor = mat3x3f(skin[0].xyz, skin[1].xyz, skin[2].xyz) * nor;
    }
#endif
#ifdef INSTANCED
    let model = mat4x4f(input.inInst0, input.inInst1,
                        input.inInst2, input.inInst3);
    out.pos = u.mvp * model * vec4f(pos, 1.0);
#else
    let model = u.matModel;
    out.pos = u.mvp * vec4f(pos, 1.0);
#endif
    // Cofactor matrix: correct normals under non-uniform scale.
    let wn = cross(model[1].xyz, model[2].xyz) * nor.x +
             cross(model[2].xyz, model[0].xyz) * nor.y +
             cross(model[0].xyz, model[1].xyz) * nor.z;
    let nl = length(wn);
    let n = select(vec3f(0.0), wn / nl, nl > 1e-6);
    let lit = 0.45 + 0.55 * max(dot(n, normalize(vec3f(0.35, 0.85, 0.4))), 0.0);
    var instColor = vec4f(1.0);
#ifdef INSTANCED
    instColor = input.inInstColor;
#endif
    let litColor = vec4f(u.colDiffuse.rgb * input.inColor.rgb *
                             instColor.rgb * lit,
                         u.colDiffuse.a * input.inColor.a * instColor.a);
    // params.x: 0 passthrough, 1 CPU-style lighting, 2 baked
    // primitive shading (vertex color already carries the face
    // shade; only colDiffuse/instance tint multiply it).
    let bakedColor = vec4f(u.colDiffuse.rgb * input.inColor.rgb *
                               instColor.rgb,
                           u.colDiffuse.a * input.inColor.a *
                               instColor.a);
    out.vColor = select(mix(input.inColor, litColor, u.params.x),
                        bakedColor, u.params.x > 1.5);
    out.vUV = input.inUV;
    return out;
}
