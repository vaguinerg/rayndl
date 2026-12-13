#version 450
// Full precision everywhere, declared explicitly: on Mali
// (Galaxy A17) RelaxedPrecision/mediump would run in fp16 and
// break world positions, shadow matrices and depth bias,
// while SwiftShader on desktop always computes fp32 and would
// hide the bug. No mediump/lowp in this module, on purpose.
precision highp float;
precision highp int;
// rayndl lights module: shadow depth fragment shader.
layout(location = 0) out vec4 outColor;
void main() {
    outColor = vec4(gl_FragCoord.z, 0.0, 0.0, 1.0);
}
