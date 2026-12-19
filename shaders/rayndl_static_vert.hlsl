// rayndl static-mesh vertex shader family (see rayndl_static.vert
// for the four variants). The #ifdef blocks are resolved by
// tools/build_shaders.sh before dxc runs (or stay as HLSL
// preprocessor conditionals when compiled with -DINSTANCED /
// -DSKINNED).
// StaticVert attributes: color unorm8x4, uv float2, position
// float3, normal snorm8x4 (normalized formats arrive as float4);
// skinned adds bone ids/weights unorm8x4, instanced adds the
// instance matrix columns.
struct VSInput {
    float4 color : TEXCOORD1;
    float2 uv : TEXCOORD2;
    float3 modelPos : TEXCOORD4;
    float4 normal : TEXCOORD5;
#ifdef SKINNED
    float4 boneIds : TEXCOORD7;
    float4 boneWeights : TEXCOORD8;
#endif
#ifdef INSTANCED
    float4 inst0 : TEXCOORD9;
    float4 inst1 : TEXCOORD10;
    float4 inst2 : TEXCOORD11;
    float4 inst3 : TEXCOORD12;
    float4 instColor : TEXCOORD13;
#endif
};
struct VSOutput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
};
cbuffer StaticUniforms : register(b0, space1) {
    float4x4 mvp;
    float4x4 matModel;
    float4 colDiffuse;
    float4 params; // x: 1 = CPU-style lighting, 0 = passthrough
#ifdef SKINNED
    float4x4 boneMatrices[128];
#endif
};
VSOutput main(VSInput input) {
    VSOutput output;
    float3 pos = input.modelPos;
    float3 nor = input.normal.xyz;
#ifdef SKINNED
    float4 w = input.boneWeights;
    float totalWeight = w.x + w.y + w.z + w.w;
    if (totalWeight > 1e-6) {
        float4x4 skin =
            w.x * boneMatrices[int(input.boneIds.x * 255.0 + 0.5)] +
            w.y * boneMatrices[int(input.boneIds.y * 255.0 + 0.5)] +
            w.z * boneMatrices[int(input.boneIds.z * 255.0 + 0.5)] +
            w.w * boneMatrices[int(input.boneIds.w * 255.0 + 0.5)];
        pos = mul(skin, float4(pos, 1.0)).xyz;
        nor = mul((float3x3)skin, nor);
    }
#endif
#ifdef INSTANCED
    float4x4 model = float4x4(input.inst0, input.inst1,
                              input.inst2, input.inst3);
    output.pos = mul(mvp, mul(model, float4(pos, 1.0)));
#else
    float4x4 model = matModel;
    output.pos = mul(mvp, float4(pos, 1.0));
#endif
    float3 wn = cross(model[1].xyz, model[2].xyz) * nor.x +
                cross(model[2].xyz, model[0].xyz) * nor.y +
                cross(model[0].xyz, model[1].xyz) * nor.z;
    float nl = length(wn);
    float3 n = nl > 1e-6 ? wn / nl : float3(0.0, 0.0, 0.0);
    float lit = 0.45 + 0.55 * max(dot(n, normalize(float3(0.35, 0.85, 0.4))), 0.0);
    float4 instColor = float4(1.0, 1.0, 1.0, 1.0);
#ifdef INSTANCED
    instColor = input.instColor;
#endif
    float4 litColor = float4(colDiffuse.rgb * input.color.rgb *
                                 instColor.rgb * lit,
                             colDiffuse.a * input.color.a *
                                 instColor.a);
    output.color = params.x > 1.5
        ? float4(colDiffuse.rgb * input.color.rgb * instColor.rgb,
                 colDiffuse.a * input.color.a * instColor.a)
        : lerp(input.color, litColor, params.x);
    output.uv = input.uv;
    return output;
}
