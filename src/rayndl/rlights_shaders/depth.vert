#version 450
layout(location = 0) in vec4 inPos;
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec4 inModelPos;
layout(location = 5) in vec4 inNormal;
layout(location = 0) out vec4 fragColor;
layout(location = 1) out vec2 fragUV;
layout(location = 2) out vec3 fragPos;
layout(set = 1, binding = 0) uniform U {
  mat4 mvp;
  mat4 matModel;
  vec2 tileScale;  // atlas tile size / atlas size
  vec2 tileOffset; // NDC offset of the tile center
} u;
void main() {
  fragColor = inColor;
  fragUV = inUV;
  fragPos = vec3(u.matModel * vec4(inModelPos.xyz, 1.0));
  gl_Position = u.mvp * vec4(inModelPos.xyz, 1.0);
  gl_Position.xy = gl_Position.xy * u.tileScale +
                   u.tileOffset * gl_Position.w;
}
