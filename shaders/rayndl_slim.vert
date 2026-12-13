#version 450
// rayndl slim 2D batch vertex shader: 20-byte indexed vertices
// (clip-space xy float2, uv float2, unorm8x4 color) for the
// default-shader 2D/HUD/text batch. 2D clip positions always have
// z = 0 and w = 1, so they are not stored; the fragment shaders
// (color/tex/alpha) are shared with the full 192-byte batch.
layout(location = 0) in vec2 inPos;
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 0) out vec4 vColor;
layout(location = 1) out vec2 vUV;
void main() {
    gl_Position = vec4(inPos, 0.0, 1.0);
    vColor = inColor;
    vUV = inUV;
}
