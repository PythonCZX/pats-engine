module noise;

float4 permute4(float4 x) {
    return fmod(((x * 34.0) + 1.0) * x, 289.0);
}

float4 taylor_inv_sqrt(float4 r) {
    return 1.79284291400159 - 0.85373472095314 * r;
}

public float snoise3d(float3 v) {
    const float2 C = float2(1.0 / 6.0, 1.0 / 3.0);
    const float4 D = float4(0.0, 0.5, 1.0, 2.0);

    float3 i = floor(v + dot(v, C.yyy));
    float3 x0 = v - i + dot(i, C.xxx);

    float3 g = step(x0.yzx, x0.xyz);
    float3 l = 1.0 - g;
    float3 i1 = min(g.xyz, l.zxy);
    float3 i2 = max(g.xyz, l.zxy);

    float3 x1 = x0 - i1 + C.xxx;
    float3 x2 = x0 - i2 + C.yyy;
    float3 x3 = x0 - D.yyy;

    i = fmod(i, 289.0);
    float4 p = permute4(permute4(permute4(
                i.z + float4(0.0, i1.z, i2.z, 1.0))
              + i.y + float4(0.0, i1.y, i2.y, 1.0))
              + i.x + float4(0.0, i1.x, i2.x, 1.0));

    float n_ = 1.0 / 7.0;
    float3 ns = n_ * D.wyz - D.xzx;

    float4 j = p - 49.0 * floor(p * ns.z * ns.z);
    float4 x_ = floor(j * ns.z);
    float4 y_ = floor(j - 7.0 * x_);

    float4 x = x_ * ns.x + ns.yyyy;
    float4 y = y_ * ns.x + ns.yyyy;
    float4 h = 1.0 - abs(x) - abs(y);

    float4 b0 = float4(x.xy, y.xy);
    float4 b1 = float4(x.zw, y.zw);

    float4 s0 = floor(b0) * 2.0 + 1.0;
    float4 s1 = floor(b1) * 2.0 + 1.0;
    float4 sh = -step(h, float4(0.0, 0.0, 0.0, 0.0));

    float4 a0 = b0.xzyw + s0.xzyw * sh.xxyy;
    float4 a1 = b1.xzyw + s1.xzyw * sh.zzww;

    float3 p0 = float3(a0.xy, h.x);
    float3 p1 = float3(a0.zw, h.y);
    float3 p2 = float3(a1.xy, h.z);
    float3 p3 = float3(a1.zw, h.w);

    float4 norm = taylor_inv_sqrt(float4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3)));
    p0 *= norm.x;
    p1 *= norm.y;
    p2 *= norm.z;
    p3 *= norm.w;

    float4 m = max(0.6 - float4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
    m = m * m;
    return 42.0 * dot(m * m, float4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
}

float3 potential_vec(float3 p) {
    return float3(
        snoise3d(p + float3(0.0, 13.7, 29.3)),
        snoise3d(p + float3(41.2, 5.1, 17.9)),
        snoise3d(p + float3(23.8, 67.4, 3.6))
    );
}

public float3 curl_noise(float3 p) {
    const float eps = 0.01;
    const float inv2e = 0.5 / eps;

    float3 px1 = potential_vec(p + float3(eps, 0.0, 0.0));
    float3 px0 = potential_vec(p - float3(eps, 0.0, 0.0));
    float3 py1 = potential_vec(p + float3(0.0, eps, 0.0));
    float3 py0 = potential_vec(p - float3(0.0, eps, 0.0));
    float3 pz1 = potential_vec(p + float3(0.0, 0.0, eps));
    float3 pz0 = potential_vec(p - float3(0.0, 0.0, eps));

    float dFz_dy = (py1.z - py0.z) * inv2e;
    float dFy_dz = (pz1.y - pz0.y) * inv2e;
    float dFx_dz = (pz1.x - pz0.x) * inv2e;
    float dFz_dx = (px1.z - px0.z) * inv2e;
    float dFy_dx = (px1.y - px0.y) * inv2e;
    float dFx_dy = (py1.x - py0.x) * inv2e;

    return float3(dFz_dy - dFy_dz, dFx_dz - dFz_dx, dFy_dx - dFx_dy);
}

[[vk::binding(20, 0)]] RWStructuredBuffer<float4> g_noise_out;

// Curl-noise pass
[shader("compute")]
[numthreads(64, 1, 1)]
void noise_probe(uint3 tid : SV_DispatchThreadID) {
    float3 p = float3(float(tid.x) * 0.05, 0.3, -0.7);
    g_noise_out[tid.x] = float4(curl_noise(p), snoise3d(p));
}
