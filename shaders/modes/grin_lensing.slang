import pat_sdf;

public struct GrinParams {
    public float4 cam_pos;
    public float4 cam_fwd;
    public float4 cam_right;
    public float4 cam_up;
    public float4 bbox_min_tau;    // xyz = bbox_min, w = shell_tau
    public float4 bbox_max_pad;    // xyz = bbox_max, w = unused
    public uint width;
    public uint height;
    public uint num_nodes;
    public uint k_neighbors;
    public float lambda_scale;
    public float alpha;
    public float beta;
    public float dispersion;
    public float step_size;
    public uint max_steps;
    public float channel_scale;    // 1.0 = G, 0.84 = R, 1.18 = B
    public uint channel_id;        // 0 = G (primary), 1 = R, 2 = B
};

public struct GrinRayState {
    public float4 pos_rem;         // xyz = current pos, w = remaining dist (<= 0 => done)
    public float4 mom_caustic;     // xyz = momentum p, w = integrated curvature
    public float4 tint_minphi;     // xyz = surface tint, w = min |phi| along ray
    public float4 exit_flags;      // xyz = primary G hdr / exit, w = 1.0 if entered shell else 0.0
};

[[vk::binding(0, 0)]] ConstantBuffer<GrinParams> g_params;
[[vk::binding(1, 0)]] StructuredBuffer<TorusPrimitive> g_tori;
[[vk::binding(2, 0)]] StructuredBuffer<BVHNode> g_bvh_nodes;
[[vk::binding(3, 0)]] StructuredBuffer<float4> g_points_h;
[[vk::binding(4, 0)]] WTexture2D<float4> g_out_hdr;
[[vk::binding(5, 0)]] RWStructuredBuffer<Atomic<uint>> g_counters;
[[vk::binding(6, 0)]] RWStructuredBuffer<GrinRayState> g_states;
[[vk::binding(7, 0)]] RWStructuredBuffer<float4> g_rgb_accum;

float3 sample_hdri(float3 dir) {
    float3 d = normalize(dir);
    float y = d.y;
    float phi = atan2(d.z, d.x);

    // High-contrast dark architectural studio HDRI (#07090D-#0B0E14 floor) for unmistakable ray bending
    float3 zenith = float3(0.003, 0.006, 0.014);
    float3 horizon = float3(0.018, 0.030, 0.062);
    float3 nadir = float3(0.002, 0.003, 0.006);
    float3 sky = (y >= 0.0)
        ? lerp(horizon, zenith, pow(clamp(y, 0.0, 1.0), 0.55))
        : lerp(horizon * 0.6, nadir, pow(clamp(-y, 0.0, 1.0), 0.55));

    // Studio softbox key + cyan rim strip + crisp spherical perspective grid
    float3 key_dir = normalize(float3(0.55, 0.45, -0.68));
    float key_spot = pow(max(dot(d, key_dir), 0.0), 36.0) * 3.2;
    float3 rim_dir = normalize(float3(-0.70, 0.25, -0.65));
    float rim_spot = pow(max(dot(d, rim_dir), 0.0), 22.0) * 2.4;

    float grid_u = abs(frac(phi / 0.26179939 + 0.5) - 0.5);
    float grid_v = abs(frac((asin(clamp(y, -1.0, 1.0)) + 1.5707963) / 0.26179939 + 0.5) - 0.5);
    float line_u = smoothstep(0.042, 0.010, grid_u);
    float line_v = smoothstep(0.042, 0.010, grid_v);
    float grid = max(line_u, line_v) * 0.42;

    float horizon_band = exp(-abs(y) * 24.0) * 0.55;
    return sky
        + float3(1.0, 0.78, 0.48) * key_spot
        + float3(0.12, 0.78, 1.0) * rim_spot
        + float3(0.85, 0.88, 0.98) * horizon_band
        + float3(0.24, 0.56, 0.96) * grid;
}

bool intersect_aabb(float3 ro, float3 rd, float3 bmin, float3 bmax, out float t_near, out float t_far) {
    float3 inv_d = 1.0 / (sign(rd) * max(abs(rd), float3(1e-6, 1e-6, 1e-6)));
    float3 t0 = (bmin - ro) * inv_d;
    float3 t1 = (bmax - ro) * inv_d;
    float3 tmin = min(t0, t1);
    float3 tmax = max(t0, t1);
    t_near = max(max(tmin.x, tmin.y), tmin.z);
    t_far = min(min(tmax.x, tmax.y), tmax.z);
    return t_far > max(t_near, 0.0);
}

[shader("compute")]
[numthreads(8, 8, 1)]
