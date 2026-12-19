#version 450
// Instanced 2D quad: unit corner (slot 0) + per-instance dest
// clip rect, uv rect, color and SDF params (slot 1, 64 bytes).
layout(location = 0) in vec2 inCorner;
layout(location = 1) in vec4 inDest;   // clip x, y(top), w, -h
layout(location = 2) in vec4 inUv;     // u, v, uw, vh
layout(location = 3) in vec4 inColor;
layout(location = 4) in vec4 inParams; // kind, a, b, aspect
layout(location = 0) out vec4 vColor;
layout(location = 1) out vec2 vUV;
layout(location = 2) out vec2 vLocal;
layout(location = 3) out vec4 vParams;
void main() {
    vec2 clip = inDest.xy + inCorner * inDest.zw;
    gl_Position = vec4(clip, 0.0, 1.0);
    vColor = inColor;
    vUV = inUv.xy + inCorner * inUv.zw;
    vLocal = inCorner;
    vParams = inParams;
}
