#version 450
layout(location = 0) in vec4 vColor;
layout(location = 1) in vec2 vUV;
layout(location = 2) in vec2 vLocal;
layout(location = 3) in vec4 vParams;
layout(location = 0) out vec4 outColor;
layout(set = 2, binding = 0) uniform sampler2D uTex;
// kind: 0 color, 1 texture, 2 alpha texture, 3 circle/ellipse,
// 4 ring (a = inner/outer), 5 rounded rect (a = radius/height)
void main() {
    int kind = int(vParams.x + 0.5);
    if (kind == 1) { outColor = vColor * texture(uTex, vUV); return; }
    if (kind == 2) {
        outColor = vec4(vColor.rgb, vColor.a * texture(uTex, vUV).r);
        return;
    }
    if (kind == 0) { outColor = vColor; return; }
    float aspect = max(vParams.w, 0.001);
    vec2 p = vec2((vLocal.x - 0.5) * aspect, vLocal.y - 0.5);
    float d;
    if (kind == 3) {
        d = length(p) - 0.5;
    } else if (kind == 4) {
        float r = length(p);
        d = max(r - 0.5, vParams.y * 0.5 - r);
    } else {
        vec2 halfSize = vec2(0.5 * aspect, 0.5);
        float rad = clamp(vParams.y, 0.0, 0.5);
        vec2 q = abs(p) - (halfSize - rad);
        d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad;
    }
    float aa = max(fwidth(d), 0.001);
    float alpha = 1.0 - smoothstep(-aa, aa, d);
    outColor = vec4(vColor.rgb, vColor.a * alpha);
}
