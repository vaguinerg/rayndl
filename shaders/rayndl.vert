#version 450
// rayndl vertex shader: position already arrives in clip space (2D/3D
// projection happens on the CPU), color and uv per vertex. No uniforms.
layout(location = 0) in vec4 inPos;
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 0) out vec4 vColor;
layout(location = 1) out vec2 vUV;
void main() {
    gl_Position = inPos;
    vColor = inColor;
    vUV = inUV;
}
