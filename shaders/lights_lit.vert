#version 450
// Selective precision: world position and shadow clip stay
// highp (fp16 there breaks positions/shadow bias on Mali,
// Galaxy A17; SwiftShader fp32 would hide it); color, uv and
// normal are mediump (bounded values, fp16 is plenty).
precision highp float;
precision highp int;
// rayndl lights module: lit vertex shader (see src/rayndl/lights.nim).
// Compiled to SPIR-V by tools/build_lights_shaders.sh and embedded
// as escaped strings; nothing is compiled on the device.
// Inputs use rayndl's fixed attribute locations and stay within
// the static-mesh layout (no clip position at location 0), so
// DrawModel/DrawMesh draw indexed from the persistent GPU buffers.
// The INSTANCED variant reads the per-instance matrix columns.
layout(location = 1) in vec4 vertexColor;
layout(location = 2) in vec2 vertexTexCoord;
layout(location = 4) in vec3 vertexPosition;
layout(location = 5) in vec4 vertexNormal;
#ifdef INSTANCED
layout(location = 9) in vec4 instanceCol0;
layout(location = 10) in vec4 instanceCol1;
layout(location = 11) in vec4 instanceCol2;
layout(location = 12) in vec4 instanceCol3;
#endif
layout(location = 0) out mediump vec4 fragColor;
layout(location = 1) out mediump vec2 fragTexCoord;
layout(location = 2) out highp vec3 fragWorldPos;
layout(location = 3) out mediump vec3 fragNormal;
layout(location = 4) out highp vec3 fragLightClip;
// SDL_GPU: vertex uniforms live in descriptor set 1 (Vulkan).
// mvp/matModel/matNormal are auto-fed by rayndl on mesh draws.
layout(set = 1, binding = 0) uniform VertexUniforms {
    mat4 mvp;
    mat4 matModel;
    mat4 matNormal;
    mat4 lightViewProj;
    vec4 shadowOffset; // x: normal offset in world units
} u;
void main() {
#ifdef INSTANCED
    mat4 model = mat4(instanceCol0, instanceCol1,
                      instanceCol2, instanceCol3);
    vec4 world = model * vec4(vertexPosition, 1.0);
    gl_Position = u.mvp * world;
    vec3 n = mat3(model) * vertexNormal.xyz;
#else
    vec4 world = u.matModel * vec4(vertexPosition, 1.0);
    gl_Position = u.mvp * vec4(vertexPosition, 1.0);
    vec3 n = mat3(u.matNormal) * vertexNormal.xyz;
#endif
    float nl = length(n);
    fragNormal = nl > 1e-6 ? n / nl : vec3(0.0, 1.0, 0.0);
    fragWorldPos = world.xyz;
    fragColor = vertexColor;
    fragTexCoord = vertexTexCoord;
    // Sample the shadow map slightly off the surface along the
    // normal: cheap, robust acne protection on mobile GPUs.
    vec3 shadowPos = world.xyz + fragNormal * u.shadowOffset.x;
    // Ortho sun projection: w is always 1, pass xyz only.
    fragLightClip = (u.lightViewProj * vec4(shadowPos, 1.0)).xyz;
}
