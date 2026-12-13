#version 450
// rayndl rlights (lean) depth vertex shader, static-mesh skinned
// variant: same uniform block (plus the appended boneMatrices
// array) and outputs as depth_static.vert, with GPU skinning so
// animated shadow casters cast from their posed vertices, not
// the bind pose. Registered via
// attachStaticVertexShaderVariant(skinned = true).
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec4 inModelPos;
layout(location = 5) in vec4 inNormal;
layout(location = 7) in vec4 inBoneIds;
layout(location = 8) in vec4 inBoneWeights;
layout(location = 0) out vec4 fragColor;
layout(location = 1) out vec2 fragUV;
layout(location = 2) out vec3 fragPos;
layout(set = 1, binding = 0) uniform U {
  mat4 mvp;
  mat4 matModel;
  vec2 tileScale;  // atlas tile size / atlas size
  vec2 tileOffset; // NDC offset of the tile center
  mat4 boneMatrices[128];
} u;
void main() {
  vec3 pos = inModelPos.xyz;
  vec4 w = inBoneWeights;
  float totalWeight = w.x + w.y + w.z + w.w;
  if (totalWeight > 1e-6) {
    mat4 skin =
        w.x * u.boneMatrices[int(inBoneIds.x * 255.0 + 0.5)] +
        w.y * u.boneMatrices[int(inBoneIds.y * 255.0 + 0.5)] +
        w.z * u.boneMatrices[int(inBoneIds.z * 255.0 + 0.5)] +
        w.w * u.boneMatrices[int(inBoneIds.w * 255.0 + 0.5)];
    pos = vec3(skin * vec4(pos, 1.0));
  }
  fragColor = inColor;
  fragUV = inUV;
  fragPos = vec3(u.matModel * vec4(pos, 1.0));
  gl_Position = u.mvp * vec4(pos, 1.0);
  gl_Position.xy = gl_Position.xy * u.tileScale +
                   u.tileOffset * gl_Position.w;
}
