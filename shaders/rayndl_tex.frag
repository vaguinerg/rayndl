#version 450
layout(location = 0) in vec4 vColor;
layout(location = 1) in vec2 vUV;
layout(location = 0) out vec4 outColor;
// SDL_GPU: samplers de fragmento vivem no descriptor set 2 (Vulkan).
layout(set = 2, binding = 0) uniform sampler2D uTex;
void main() { outColor = vColor * texture(uTex, vUV); }
