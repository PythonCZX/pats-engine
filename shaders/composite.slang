public struct CompositeParams {
    public uint width;
    public uint height;
    public uint mode_id;
    public uint gpu_us_int;
    public uint query_count;
    public uint mqueries_x100;
    public uint accum_frames;
    public uint flags;
};

[[vk::binding(0, 0)]] ConstantBuffer<CompositeParams> g_cparams;
[[vk::binding(1, 0)]] Texture2D<float4> g_hdr_tex;

struct VSOut {
    float4 pos : SV_Position;
    float2 uv : TEXCOORD0;
};

[shader("vertex")]
VSOut vs_main(uint vid : SV_VertexID) {
    VSOut o;
    float2 uv = float2(float((vid << 1u) & 2u), float(vid & 2u));
    o.uv = uv;
    o.pos = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0);
    return o;
}

float3 aces_filmic(float3 x) {
    float a = 2.51;
    float b = 0.03;
    float c = 2.43;
    float d = 0.59;
    float e = 0.14;
    return clamp((x * (a * x + b)) / (x * (c * x + d) + e), 0.0, 1.0);
}

// Crisp 7-segment digit renderer in normalized cell coords [0, 1]^2
float seg_box(float2 p, float2 c, float2 half_sz) {
    float2 d = abs(p - c) - half_sz;
    return (d.x <= 0.0 && d.y <= 0.0) ? 1.0 : 0.0;
}

