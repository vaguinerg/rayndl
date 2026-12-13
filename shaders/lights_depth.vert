#version 450
// Full precision everywhere, declared explicitly: on Mali
// (Galaxy A17) RelaxedPrecision/mediump would run in fp16 and
// break world positions, shadow matrices and depth bias,
// while SwiftShader on desktop always computes fp32 and would
// hide the bug. No mediump/lowp in this module, on purpose.
precision highp float;
precision highp int;
// rayndl lights module: shadow depth vertex shader. Draws the
// scene from the sun into the shadow map; the fragment stage
// stores gl_FragCoord.z in the red channel of an RGBA8 target
// (a conservative format every Mali supports as color + sampler).
layout(location = 4) in vec3 vertexPosition;
#ifdef INSTANCED
layout(location = 9) in vec4 instanceCol0;
layout(location = 10) in vec4 instanceCol1;
layout(location = 11) in vec4 instanceCol2;
layout(location = 12) in vec4 instanceCol3;
#endif
layout(set = 1, binding = 0) uniform VertexUniforms {
    mat4 mvp;
} u;
void main() {
#ifdef INSTANCED
    mat4 model = mat4(instanceCol0, instanceCol1,
                      instanceCol2, instanceCol3);
    gl_Position = u.mvp * model * vec4(vertexPosition, 1.0);
#else
    gl_Position = u.mvp * vec4(vertexPosition, 1.0);
#endif
}
