#version 450
// rayndl rlights (lean) model vertex shader, static-mesh
// instanced variant: same uniform block and outputs as
// model.vert, but no clip position input (location 0), so
// RLG_DrawMeshInstanced draws indexed instanced from the
// persistent static buffers (full 48-byte layout) with only the
// instance matrices uploaded per frame. Registered via
// attachStaticVertexShaderVariant(instanced = true).
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec4 inModelPos;
layout(location = 5) in vec4 inNormal;
layout(location = 6) in vec4 inTangent;
layout(location = 9) in vec4 inst0;
layout(location = 10) in vec4 inst1;
layout(location = 11) in vec4 inst2;
layout(location = 12) in vec4 inst3;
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
  // Instanced draws: mvp is proj*view and the instance attribute
  // carries the full model transform (raylib semantics).
  mat4 model = u.matModel;
  if (u.useInstancing != 0)
    model = mat4(inst0, inst1, inst2, inst3);
  fragColor = inColor;
  fragUV = inUV;
  fragPos = vec3(model * vec4(inModelPos.xyz, 1.0));
  fragNormal = normalize(mat3(model) * inNormal.xyz);
  fragTangent = normalize(mat3(model) * inTangent.xyz);
  gl_Position = u.useInstancing != 0
      ? u.mvp * vec4(fragPos, 1.0)
      : u.mvp * vec4(inModelPos.xyz, 1.0);
}
