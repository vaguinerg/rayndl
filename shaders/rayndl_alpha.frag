#version 450
layout(location = 0) in vec4 vColor;
layout(location = 1) in vec2 vUV;
layout(location = 0) out vec4 outColor;
layout(set = 2, binding = 0) uniform sampler2D uTex;
void main() { outColor = vec4(vColor.rgb, vColor.a * texture(uTex, vUV).r); }
