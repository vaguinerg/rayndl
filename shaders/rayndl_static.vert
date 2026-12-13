#version 450
// rayndl static-mesh vertex shader: geometry lives in a persistent
// GPU buffer (UploadMesh), so the transform happens here instead of
// on the CPU. Lighting matches models.nim's CPU path exactly:
// ambient 0.45 + diffuse 0.55 * max(dot(n, lightDir), 0).
layout(location = 1) in vec4 inColor;
layout(location = 2) in vec2 inUV;
layout(location = 4) in vec4 inModelPos;
layout(location = 5) in vec4 inNormal;
layout(location = 0) out vec4 vColor;
layout(location = 1) out vec2 vUV;
// SDL_GPU: vertex uniforms live in descriptor set 1 (Vulkan).
layout(set = 1, binding = 0) uniform StaticUniforms {
    mat4 mvp;
    mat4 matModel;
    vec4 colDiffuse;
} u;
void main() {
    gl_Position = u.mvp * vec4(inModelPos.xyz, 1.0);
    vec3 n = normalize(mat3(u.matModel) * inNormal.xyz);
    float lit = 0.45 + 0.55 * max(dot(n, normalize(vec3(0.35, 0.85, 0.4))), 0.0);
    vColor = vec4(u.colDiffuse.rgb * inColor.rgb * lit,
                  u.colDiffuse.a * inColor.a);
    vUV = inUV;
}
