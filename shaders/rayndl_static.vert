#version 450
// rayndl static-mesh vertex shader family, compiled four ways by
// tools/build_shaders.sh (-DINSTANCED, -DSKINNED):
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
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec3 inModelPos;
layout(location = 5) in vec4 inNormal;
#ifdef SKINNED
layout(location = 7) in vec4 inBoneIds;
layout(location = 8) in vec4 inBoneWeights;
#endif
#ifdef INSTANCED
layout(location = 9) in vec4 inInst0;
layout(location = 10) in vec4 inInst1;
layout(location = 11) in vec4 inInst2;
layout(location = 12) in vec4 inInst3;
layout(location = 13) in vec4 inInstColor;
#endif
layout(location = 0) out vec4 vColor;
layout(location = 1) out vec2 vUV;
// SDL_GPU: vertex uniforms live in descriptor set 1 (Vulkan).
layout(set = 1, binding = 0) uniform StaticUniforms {
    mat4 mvp;
    mat4 matModel;
    vec4 colDiffuse;
    vec4 params; // x: 1 = CPU-style lighting, 0 = passthrough
#ifdef SKINNED
    mat4 boneMatrices[128];
#endif
} u;
void main() {
    vec3 pos = inModelPos;
    vec3 nor = inNormal.xyz;
#ifdef SKINNED
    // Bone ids arrive as unorm8 (id / 255); unscale to exact ints.
    // The weighted sum matches models.nim's CPU skinning, including
    // partial weights (sum != 1) and the zero-total-weight case,
    // which keeps the bind pose. Unused bone slots are zero
    // matrices, so an out-of-range id contributes nothing, exactly
    // like the CPU path skipping it.
    vec4 w = inBoneWeights;
    float totalWeight = w.x + w.y + w.z + w.w;
    if (totalWeight > 1e-6) {
        mat4 skin =
            w.x * u.boneMatrices[int(inBoneIds.x * 255.0 + 0.5)] +
            w.y * u.boneMatrices[int(inBoneIds.y * 255.0 + 0.5)] +
            w.z * u.boneMatrices[int(inBoneIds.z * 255.0 + 0.5)] +
            w.w * u.boneMatrices[int(inBoneIds.w * 255.0 + 0.5)];
        pos = vec3(skin * vec4(pos, 1.0));
        nor = mat3(skin) * nor;
    }
#endif
#ifdef INSTANCED
    mat4 model = mat4(inInst0, inInst1, inInst2, inInst3);
    gl_Position = u.mvp * model * vec4(pos, 1.0);
#else
    mat4 model = u.matModel;
    gl_Position = u.mvp * vec4(pos, 1.0);
#endif
    // Cofactor matrix: correct normals under non-uniform scale.
    vec3 wn = cross(model[1].xyz, model[2].xyz) * nor.x +
              cross(model[2].xyz, model[0].xyz) * nor.y +
              cross(model[0].xyz, model[1].xyz) * nor.z;
    float nl = length(wn);
    vec3 n = nl > 1e-6 ? wn / nl : vec3(0.0);
    float lit = 0.45 + 0.55 * max(dot(n, normalize(vec3(0.35, 0.85, 0.4))), 0.0);
    vec4 instColor = vec4(1.0);
#ifdef INSTANCED
    instColor = inInstColor;
#endif
    vec4 litColor = vec4(u.colDiffuse.rgb * inColor.rgb *
                             instColor.rgb * lit,
                         u.colDiffuse.a * inColor.a * instColor.a);
    // params.x: 0 passthrough, 1 CPU-style lighting, 2 baked
    // primitive shading (vertex color already carries the face
    // shade; only colDiffuse/instance tint multiply it).
    vColor = u.params.x > 1.5
        ? vec4(u.colDiffuse.rgb * inColor.rgb * instColor.rgb,
               u.colDiffuse.a * inColor.a * instColor.a)
        : mix(inColor, litColor, u.params.x);
    vUV = inUV;
}
