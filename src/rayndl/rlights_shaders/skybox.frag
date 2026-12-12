#version 450
layout(location = 0) in vec4 fragColor;
layout(location = 1) in vec2 fragUV;
layout(location = 2) in vec3 fragDir;
layout(location = 0) out vec4 outColor;
layout(set = 2, binding = 0) uniform sampler2D texture0;
layout(set = 2, binding = 7) uniform samplerCube texture7;
layout(set = 3, binding = 0) uniform U {
  vec4 colDiffuse;
  int equirect; // 1 = sample texture0 as equirectangular panorama
  int doGamma;
} u;
void main() {
  vec3 dir = normalize(fragDir);
  vec3 col;
  if (u.equirect == 1) {
    vec2 uv = vec2(atan(dir.z, dir.x) / 6.2831853 + 0.5,
                   acos(clamp(dir.y, -1.0, 1.0)) / 3.14159265);
    col = texture(texture0, uv).rgb;
  } else {
    col = texture(texture7, dir).rgb;
  }
  if (u.doGamma == 1)
    col = pow(col, vec3(1.0 / 2.2));
  outColor = vec4(col * u.colDiffuse.rgb, 1.0);
}
