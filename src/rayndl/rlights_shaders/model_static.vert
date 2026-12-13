#version 450
// rayndl rlights (lean) model vertex shader, static-mesh variant:
// same uniform block and outputs as model.vert, but no clip
// position input (location 0) and no instance columns
// (locations 9-12), so DrawMesh/DrawModel can draw indexed from
// the persistent static buffers (full 48-byte layout: tangent at
// location 6). Instanced draws keep using model.vert on the CPU
// batch path. Registered via attachStaticVertexShader.
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec4 inModelPos;
layout(location = 5) in vec4 inNormal;
layout(location = 6) in vec4 inTangent;
layout(location = 0) out vec4 fragColor;
layout(location = 1) out vec2 fragUV;
layout(location = 2) out vec3 fragPos;
layout(location = 3) out vec3 fragNormal;
layout(location = 4) out vec3 fragTangent;
layout(set = 1, binding = 0) uniform U {
  mat4 mvp;
  mat4 matModel;
  int useInstancing;
} u;
void main() {
  fragColor = inColor;
  fragUV = inUV;
  fragPos = vec3(u.matModel * vec4(inModelPos.xyz, 1.0));
  fragNormal = normalize(mat3(u.matModel) * inNormal.xyz);
  fragTangent = normalize(mat3(u.matModel) * inTangent.xyz);
  gl_Position = u.mvp * vec4(inModelPos.xyz, 1.0);
}
