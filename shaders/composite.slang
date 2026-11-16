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

float draw_digit(uint digit, float2 p) {
    // 7-segment bitmask: a(top)=1, b(tr)=2, c(br)=4, d(bot)=8, e(bl)=16, f(tl)=32, g(mid)=64
    uint masks[10] = { 63u, 6u, 91u, 79u, 102u, 109u, 125u, 7u, 127u, 111u };
    uint m = masks[min(digit, 9u)];
    float v = 0.0;
    if ((m & 1u) != 0u)  v = max(v, seg_box(p, float2(0.5, 0.12), float2(0.28, 0.06)));
    if ((m & 2u) != 0u)  v = max(v, seg_box(p, float2(0.80, 0.30), float2(0.07, 0.18)));
    if ((m & 4u) != 0u)  v = max(v, seg_box(p, float2(0.80, 0.70), float2(0.07, 0.18)));
    if ((m & 8u) != 0u)  v = max(v, seg_box(p, float2(0.5, 0.88), float2(0.28, 0.06)));
    if ((m & 16u) != 0u) v = max(v, seg_box(p, float2(0.20, 0.70), float2(0.07, 0.18)));
    if ((m & 32u) != 0u) v = max(v, seg_box(p, float2(0.20, 0.30), float2(0.07, 0.18)));
    if ((m & 64u) != 0u) v = max(v, seg_box(p, float2(0.5, 0.50), float2(0.28, 0.06)));
    return v;
}

float draw_uint(uint val, float2 px, float2 origin, float2 cell_sz, uint num_digits) {
    float hit = 0.0;
    uint tmp = val;
    for (int i = int(num_digits) - 1; i >= 0; --i) {
        uint d = tmp % 10u;
        tmp /= 10u;
        float2 cell_min = origin + float2(float(i) * cell_sz.x, 0.0);
        float2 lp = (px - cell_min) / cell_sz;
        if (lp.x >= 0.0 && lp.x <= 1.0 && lp.y >= 0.0 && lp.y <= 1.0) {
            hit = max(hit, draw_digit(d, lp));
        }
    }
    return hit;
}

[shader("fragment")]
float4 fs_main(VSOut inp) : SV_Target0 {
    int2 coord = clamp(
        int2(inp.pos.xy),
        int2(0, 0),
        int2(int(g_cparams.width) - 1, int(g_cparams.height) - 1)
    );
    float3 hdr = g_hdr_tex.Load(int3(coord, 0)).rgb;

    // ACES Filmic tone mapping + sRGB curve
    float3 ldr = pow(aces_filmic(hdr), float3(1.0 / 2.2, 1.0 / 2.2, 1.0 / 2.2));
    if ((g_cparams.flags & 1u) != 0u) {
        float2 v_uv = inp.uv * 2.0 - 1.0;
        ldr *= clamp(1.0 - 0.12 * dot(v_uv, v_uv), 0.75, 1.0);
    }

    // Subtle GPU hardware telemetry HUD strip in top-left (active when flags & 1 != 0)
    if ((g_cparams.flags & 1u) != 0u) {
        float2 px = inp.pos.xy;
        if (px.x >= 12.0 && px.x <= 264.0 && px.y >= 12.0 && px.y <= 46.0) {
            ldr = lerp(ldr, float3(0.05, 0.08, 0.12), 0.78);
            // Mode indicator pill (A=cyan, B=gold, C=magenta)
            float3 mode_col = (g_cparams.mode_id == 0u)
                ? float3(0.25, 0.88, 1.0)
                : ((g_cparams.mode_id == 1u) ? float3(1.0, 0.68, 0.22) : float3(0.92, 0.36, 0.95));
            if (px.x >= 18.0 && px.x <= 30.0 && px.y >= 18.0 && px.y <= 40.0) {
                ldr = mode_col;
            }
            // GPU microseconds readout + query count readout
            float digits_us = draw_uint(g_cparams.gpu_us_int, px, float2(38.0, 19.0), float2(12.0, 20.0), 7u);
            float digits_q = draw_uint(g_cparams.query_count / 1000u, px, float2(140.0, 19.0), float2(12.0, 20.0), 6u);
            ldr = lerp(ldr, float3(0.92, 0.98, 1.0), max(digits_us, digits_q));
        }
    }

    return float4(ldr, 1.0);
}
