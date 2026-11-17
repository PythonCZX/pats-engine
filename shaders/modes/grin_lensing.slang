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
void grin_init(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_params.width || tid.y >= g_params.height) {
        return;
    }
    uint idx = tid.y * g_params.width + tid.x;
    float2 uv = (float2(tid.xy) + 0.5) / float2(float(g_params.width), float(g_params.height));
    float2 ndc = uv * 2.0 - 1.0;
    ndc.y = -ndc.y;

    float3 ro = g_params.cam_pos.xyz;
    float3 rd = normalize(g_params.cam_fwd.xyz + ndc.x * g_params.cam_right.xyz + ndc.y * g_params.cam_up.xyz);

    float3 bmin = g_params.bbox_min_tau.xyz - float3(0.28, 0.28, 0.28);
    float3 bmax = g_params.bbox_max_pad.xyz + float3(0.28, 0.28, 0.28);

    GrinRayState st;
    float t_near, t_far;
    if (!intersect_aabb(ro, rd, bmin, bmax, t_near, t_far)) {
        st.pos_rem = float4(ro, -1.0);
        st.mom_caustic = float4(rd, 0.0);
        st.tint_minphi = float4(1.0, 1.0, 1.0, 1e6);
        st.exit_flags = float4(0.0, 0.0, 0.0, 0.0);
        g_states[idx] = st;
        g_rgb_accum[idx] = float4(sample_hdri(rd), 0.0);
        return;
    }

    float t_start = max(t_near, 0.0);
    float max_dist = max(t_far - t_start, 0.20);
    float3 entry_x = ro + rd * t_start;

    if (g_params.channel_id == 0u) {
        SDFSample s0 = eval_pat_sdf(
            entry_x, g_tori, g_bvh_nodes, g_points_h,
            g_params.num_nodes, g_params.lambda_scale, g_params.k_neighbors
        );
        g_counters[0].add(1u);
        float alpha_c = g_params.alpha * g_params.channel_scale;
        float n0 = 1.0 + alpha_c * exp(-g_params.beta * abs(s0.phi));
        st.pos_rem = float4(entry_x, max_dist);
        st.mom_caustic = float4(rd * n0, 0.0);
        st.tint_minphi = float4(s0.color, abs(s0.phi));
        st.exit_flags = float4(0.0, 0.0, 0.0, 1.0);
        g_states[idx] = st;
        g_rgb_accum[idx] = float4(0.0, 0.0, 0.0, 0.0);
    } else {
        GrinRayState prev = g_states[idx];
        if (prev.tint_minphi.w >= g_params.bbox_min_tau.w) {
            st = prev;
            st.pos_rem.w = -1.0;
            g_states[idx] = st;
            return;
        }
        st.pos_rem = float4(entry_x, max_dist);
        st.mom_caustic = float4(rd, 0.0);
        st.tint_minphi = prev.tint_minphi;
        st.exit_flags = float4(0.0, 0.0, 0.0, 1.0);
        g_states[idx] = st;
    }
}

[shader("compute")]
[numthreads(8, 8, 1)]
void grin_step(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_params.width || tid.y >= g_params.height) {
        return;
    }
    uint idx = tid.y * g_params.width + tid.x;
    GrinRayState st = g_states[idx];
    if (st.pos_rem.w <= 0.0) {
        return;
    }

    float3 x = st.pos_rem.xyz;
    float3 p = st.mom_caustic.xyz;

    // Fast 1-NN LBVH check outside the refractive shell to skip full k-NN torus blend in empty air
    float d1 = eval_pat_1nn_dist(x, g_bvh_nodes, g_points_h, g_params.num_nodes);
    if (d1 > g_params.bbox_min_tau.w * 1.4) {
        g_counters[0].add(1u);
        float ds_far = clamp(d1 * 0.55, g_params.step_size, 0.22);
        st.pos_rem = float4(x + ds_far * normalize(p), st.pos_rem.w - ds_far);
        g_states[idx] = st;
        return;
    }

    SDFSample s = eval_pat_sdf(
        x, g_tori, g_bvh_nodes, g_points_h,
        g_params.num_nodes, g_params.lambda_scale, g_params.k_neighbors
    );
    g_counters[0].add(1u);

    float abs_phi = abs(s.phi);
    if (abs_phi < st.tint_minphi.w) {
        st.tint_minphi = float4(s.color, abs_phi);
    }

    float alpha_c = g_params.alpha * g_params.channel_scale;
    float beta = g_params.beta;
    float e = exp(-beta * abs_phi);
    float n = 1.0 + alpha_c * e;
    float sgn_phi = (s.phi >= 0.0) ? 1.0 : -1.0;
    float3 grad_n = (-alpha_c * beta * e * sgn_phi) * s.grad;

    float ds = clamp(max(abs_phi * 0.45, g_params.step_size), g_params.step_size, 0.16);
    float3 p_half = p + 0.5 * ds * grad_n;
    float3 x_next = x + ds * (p_half / n);
    float3 p_next = p + ds * grad_n;

    st.pos_rem = float4(x_next, st.pos_rem.w - ds);
    st.mom_caustic = float4(p_next, st.mom_caustic.w + length(p_next - p));
    g_states[idx] = st;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void grin_channel_store(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_params.width || tid.y >= g_params.height) {
        return;
    }
    uint idx = tid.y * g_params.width + tid.x;
    GrinRayState st = g_states[idx];
    if (st.exit_flags.w < 0.5) {
        return;
    }
    float3 col = sample_hdri(normalize(st.mom_caustic.xyz));
    float4 acc = g_rgb_accum[idx];
    if (g_params.channel_id == 0u) {
        acc = float4(col, st.mom_caustic.w);
    } else if (g_params.channel_id == 1u && st.tint_minphi.w < g_params.bbox_min_tau.w) {
        acc.r = col.r + st.mom_caustic.w * 0.22;
    } else if (g_params.channel_id == 2u && st.tint_minphi.w < g_params.bbox_min_tau.w) {
        acc.b = col.b + st.mom_caustic.w * 0.22;
    }
    g_rgb_accum[idx] = acc;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void grin_shade(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_params.width || tid.y >= g_params.height) {
        return;
    }
    uint idx = tid.y * g_params.width + tid.x;
    GrinRayState st = g_states[idx];
    float4 acc = g_rgb_accum[idx];

    float3 hdr_col = acc.rgb;
    if (st.exit_flags.w >= 0.5) {
        float min_phi = st.tint_minphi.w;
        float caustic_g = acc.w;
        float rim_fresnel = exp(-min_phi * 28.0) * (0.04 + 0.30 * caustic_g);
        if (g_params.dispersion > 0.5 && min_phi < g_params.bbox_min_tau.w) {
            hdr_col += float3(0.0, caustic_g * 0.16, 0.0)
                + float3(0.28, 0.72, 1.0) * rim_fresnel;
        } else {
            hdr_col += float3(0.25, 0.62, 1.0) * (caustic_g * 0.18 + rim_fresnel);
        }
    }

    g_out_hdr.Store(tid.xy, float4(hdr_col, 1.0));
}
