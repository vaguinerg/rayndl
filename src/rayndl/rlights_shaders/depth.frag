#version 450
// Depth in the R channel: clip-space z for dir/spot, or
// distance/farPlane for omni (mode 1).
layout(location = 0) in vec4 fragColor;
layout(location = 1) in vec2 fragUV;
layout(location = 2) in vec3 fragPos;
layout(location = 0) out vec4 outColor;
layout(set = 2, binding = 0) uniform sampler2D texture0;
layout(set = 3, binding = 0) uniform U {
  vec4 colDiffuse;
  vec3 lightPos;
  float farPlane;
  int mode;
} u;
void main() {
  float d = gl_FragCoord.z;
  if (u.mode == 1)
    d = length(fragPos - u.lightPos) / max(u.farPlane, 0.001);
  outColor = vec4(d, 0.0, 0.0, 1.0) *
             texture(texture0, vec2(0.5)) * u.colDiffuse;
}
