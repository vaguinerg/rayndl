Texture2D uTex : register(t0, space2);
SamplerState uSampler : register(s0, space2);
struct PSInput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
    float2 local : TEXCOORD2;
    float4 params : TEXCOORD3;
};
float4 main(PSInput input) : SV_Target {
    int kind = int(input.params.x + 0.5);
    if (kind == 1) return input.color * uTex.Sample(uSampler, input.uv);
    if (kind == 2) return float4(input.color.rgb,
        input.color.a * uTex.Sample(uSampler, input.uv).r);
    if (kind == 0) return input.color;
    float aspect = max(input.params.w, 0.001);
    float2 p = float2((input.local.x - 0.5) * aspect, input.local.y - 0.5);
    float d;
    if (kind == 3) {
        d = length(p) - 0.5;
    } else if (kind == 4) {
        float r = length(p);
        d = max(r - 0.5, input.params.y * 0.5 - r);
    } else {
        float2 halfSize = float2(0.5 * aspect, 0.5);
        float rad = clamp(input.params.y, 0.0, 0.5);
        float2 q = abs(p) - (halfSize - rad);
        d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rad;
    }
    float aa = max(fwidth(d), 0.001);
    float alpha = 1.0 - smoothstep(-aa, aa, d);
    return float4(input.color.rgb, input.color.a * alpha);
}
