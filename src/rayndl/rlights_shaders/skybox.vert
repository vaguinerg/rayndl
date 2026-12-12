#version 450
layout(location = 0) in vec4 inPos;
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec4 inModelPos;
layout(location = 5) in vec4 inNormal;
layout(location = 0) out vec4 fragColor;
layout(location = 1) out vec2 fragUV;
layout(location = 2) out vec3 fragDir;
layout(set = 1, binding = 0) uniform U { mat4 mvp; mat4 matModel; } u;
void main() {
  fragColor = inColor;
  fragUV = inUV;
  fragDir = inModelPos.xyz;
  vec4 clip = u.mvp * vec4(inModelPos.xyz, 1.0);
  gl_Position = vec4(clip.xy, clip.w, clip.w); // z = far plane
}
