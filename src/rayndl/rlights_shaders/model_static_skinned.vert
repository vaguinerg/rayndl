#version 450
// rayndl rlights (lean) model vertex shader, static-mesh skinned
// variant: same outputs as model_static.vert, plus GPU skinning
// from the full 48-byte layout (bone ids/weights at locations
// 7/8, unorm8) and a boneMatrices array appended to the uniform
// block, pushed per draw by the backend (128 bones max; meshes
// with more bones keep CPU skinning). Position, normal and
// tangent are skinned with the same weighted sum as the CPU
// path, including partial weights and the zero-total-weight
// bind-pose case. Registered via
// attachStaticVertexShaderVariant(skinned = true).
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec4 inModelPos;
layout(location = 5) in vec4 inNormal;
layout(location = 6) in vec4 inTangent;
layout(location = 7) in vec4 inBoneIds;
layout(location = 8) in vec4 inBoneWeights;
layout(location = 0) out vec4 fragColor;
layout(location = 1) out vec2 fragUV;
layout(location = 2) out vec3 fragPos;
layout(location = 3) out vec3 fragNormal;
layout(location = 4) out vec3 fragTangent;
layout(set = 1, binding = 0) uniform U {
  mat4 mvp;
  mat4 matModel;
  int useInstancing;
  mat4 boneMatrices[128];
} u;
void main() {
  vec3 pos = inModelPos.xyz;
  vec3 nor = inNormal.xyz;
  vec3 tan = inTangent.xyz;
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
    tan = mat3(skin) * tan;
  }
  fragColor = inColor;
  fragUV = inUV;
  fragPos = vec3(u.matModel * vec4(pos, 1.0));
  fragNormal = normalize(mat3(u.matModel) * nor);
  fragTangent = normalize(mat3(u.matModel) * tan);
  gl_Position = u.mvp * vec4(pos, 1.0);
}
