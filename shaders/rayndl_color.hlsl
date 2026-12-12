struct PSInput {
    float4 pos : SV_Position;
    float4 color : TEXCOORD0;
    float2 uv : TEXCOORD1;
};
float4 main(PSInput input) : SV_Target { return input.color; }
