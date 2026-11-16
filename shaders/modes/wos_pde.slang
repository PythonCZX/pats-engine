import pat_sdf;

public struct WosParams {
    public float4 cam_pos;
    public float4 cam_fwd;
    public float4 cam_right;
    public float4 cam_up;
    public float4 slice_origin;    // xyz = plane origin, w = slice axis (0=Z, 1=Y, 2=X)
    public float4 slice_normal;    // xyz = plane unit normal, w = eps_shell
    public uint width;
    public uint height;
    public uint num_nodes;
    public uint k_neighbors;
    public float lambda_scale;
    public uint walks_per_pixel;
    public uint max_walk_steps;
    public uint frame_index;
    public uint accum_count;
    public float time;
    public uint step_index;
    public uint pad1;
};

public struct WosPixelState {
    public float4 hit_phi0;        // xyz = plane hit pos, w = s0.phi (or -999.0 if off-plane)
    public float4 walker_active;   // xyz = walker pos x_k, w = 1.0 active, 0.0 terminated
    public float4 walk_accum;      // rgb = sum of walk results, w = walk count
    public float4 walk_val_rng;    // rgb = current walk result, w = unused
};

[[vk::binding(0, 0)]] ConstantBuffer<WosParams> g_wparams;
[[vk::binding(1, 0)]] StructuredBuffer<TorusPrimitive> g_tori;
[[vk::binding(2, 0)]] StructuredBuffer<BVHNode> g_bvh_nodes;
[[vk::binding(3, 0)]] StructuredBuffer<float4> g_points_h;
[[vk::binding(4, 0)]] Texture2D<float4> g_accum_prev;
[[vk::binding(5, 0)]] WTexture2D<float4> g_accum_curr;
[[vk::binding(6, 0)]] RWStructuredBuffer<Atomic<uint>> g_counters;
[[vk::binding(7, 0)]] RWStructuredBuffer<WosPixelState> g_wos_states;
[[vk::binding(8, 0)]] RWStructuredBuffer<uint> g_wos_rng;

uint pcg32(inout uint state) {
    uint old = state;
    state = old * 747796405u + 2891336453u;
    uint word = ((old >> ((old >> 28u) + 4u)) ^ old) * 277803737u;
    return (word >> 22u) ^ word;
}

float rand01(inout uint rng) {
    return float(pcg32(rng)) * 2.3283064365386963e-10;
}

float3 sample_unit_sphere(inout uint rng) {
    float z = 2.0 * rand01(rng) - 1.0;
    float phi = 6.28318530718 * rand01(rng);
    float r = sqrt(max(1.0 - z * z, 0.0));
    return float3(r * cos(phi), r * sin(phi), z);
}

// Perceptually uniform Magma/Inferno colormap (deep charcoal-violet -> coral -> bright cream)
float3 magma_colormap(float t_in) {
    float t = clamp(t_in, 0.0, 1.0);
    float3 c0 = float3(0.015, 0.018, 0.045);
    float3 c1 = float3(0.24, 0.05, 0.42);
    float3 c2 = float3(0.68, 0.16, 0.46);
    float3 c3 = float3(0.95, 0.46, 0.24);
    float3 c4 = float3(0.99, 0.96, 0.72);
    if (t < 0.25) return lerp(c0, c1, t * 4.0);
    if (t < 0.50) return lerp(c1, c2, (t - 0.25) * 4.0);
    if (t < 0.75) return lerp(c2, c3, (t - 0.50) * 4.0);
    return lerp(c3, c4, (t - 0.75) * 4.0);
}

float boundary_scalar(float3 x, SDFSample s) {
    float3 n = s.grad / max(length(s.grad), 1e-6);
    float g = 0.52 + 0.34 * n.y + 0.22 * n.x + 0.16 * s.curvature;
    return clamp(g, 0.12, 0.98);
}

[shader("compute")]
[numthreads(8, 8, 1)]
void wos_init(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_wparams.width || tid.y >= g_wparams.height) {
        return;
    }
    uint idx = tid.y * g_wparams.width + tid.x;
    float2 uv = (float2(tid.xy) + 0.5) / float2(float(g_wparams.width), float(g_wparams.height));
    float2 ndc = uv * 2.0 - 1.0;
    ndc.y = -ndc.y;

    float3 ro = g_wparams.cam_pos.xyz;
    float3 rd = normalize(g_wparams.cam_fwd.xyz + ndc.x * g_wparams.cam_right.xyz + ndc.y * g_wparams.cam_up.xyz);
    float3 p0 = g_wparams.slice_origin.xyz;
    float3 pn = normalize(g_wparams.slice_normal.xyz);
    float denom = dot(rd, pn);

    WosPixelState st;
    st.hit_phi0 = float4(0.0, 0.0, 0.0, -999.0);
    st.walker_active = float4(0.0, 0.0, 0.0, 0.0);
    st.walk_accum = float4(0.0, 0.0, 0.0, 0.0);
    st.walk_val_rng = float4(0.0, 0.0, 0.0, 0.0);

    uint rng = tid.x * 747796405u + tid.y * 2891336453u + g_wparams.frame_index * 277803737u + 1u;
    pcg32(rng);
    pcg32(rng);
    g_wos_rng[idx] = rng;

    if (abs(denom) > 1e-5) {
        float t = dot(p0 - ro, pn) / denom;
        if (t > 0.0) {
            float3 hit = ro + rd * t;
            if (length(hit) <= 1.85) {
                SDFSample s0 = eval_pat_sdf(
                    hit, g_tori, g_bvh_nodes, g_points_h,
                    g_wparams.num_nodes, g_wparams.lambda_scale, g_wparams.k_neighbors
                );
                g_counters[0].add(1u);
                st.hit_phi0 = float4(hit, s0.phi);
                float b = boundary_scalar(hit, s0);
                st.walk_val_rng = float4(b, 0.0, 0.0, 1.0);
            }
        }
    }
    g_wos_states[idx] = st;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void wos_walk_reset(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_wparams.width || tid.y >= g_wparams.height) {
        return;
    }
    uint idx = tid.y * g_wparams.width + tid.x;
    WosPixelState st = g_wos_states[idx];
    if (st.hit_phi0.w < -500.0) {
        return;
    }
    float eps = g_wparams.slice_normal.w;
    float R0 = abs(st.hit_phi0.w);
    if (R0 < eps) {
        st.walker_active = float4(st.hit_phi0.xyz, 0.0);
    } else {
        uint rng = g_wos_rng[idx];
        float3 x1 = st.hit_phi0.xyz + R0 * sample_unit_sphere(rng);
        g_wos_rng[idx] = rng;
        st.walker_active = float4(x1, 1.0);
        st.walk_val_rng.x = 0.08;
    }
    g_wos_states[idx] = st;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void wos_step(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_wparams.width || tid.y >= g_wparams.height) {
        return;
    }
    uint idx = tid.y * g_wparams.width + tid.x;
    WosPixelState st = g_wos_states[idx];
    if (st.walker_active.w < 0.5) {
        return;
    }

    float3 x = st.walker_active.xyz;
    float d1 = eval_pat_1nn_dist(x, g_bvh_nodes, g_points_h, g_wparams.num_nodes);
    g_counters[0].add(1u);

    float eps = g_wparams.slice_normal.w;
    if (d1 < eps * 2.5) {
        // Near surface shell: switch to exact PAT torus-blended SDF & boundary value
        SDFSample s = eval_pat_sdf(
            x, g_tori, g_bvh_nodes, g_points_h,
            g_wparams.num_nodes, g_wparams.lambda_scale, g_wparams.k_neighbors
        );
        g_counters[0].add(1u);
        float R = abs(s.phi);
        if (R < eps) {
            st.walk_val_rng.x = boundary_scalar(x, s);
            st.walker_active.w = 0.0;
        } else {
            uint rng = g_wos_rng[idx];
            st.walker_active.xyz = x + R * sample_unit_sphere(rng);
            g_wos_rng[idx] = rng;
        }
    } else if (dot(x, x) > 9.0) {
        st.walk_val_rng.x = 0.04;
        st.walker_active.w = 0.0;
    } else {
        uint rng = g_wos_rng[idx];
        st.walker_active.xyz = x + (d1 * 0.96) * sample_unit_sphere(rng);
        g_wos_rng[idx] = rng;
    }
    g_wos_states[idx] = st;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void wos_walk_commit(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_wparams.width || tid.y >= g_wparams.height) {
        return;
    }
    uint idx = tid.y * g_wparams.width + tid.x;
    WosPixelState st = g_wos_states[idx];
    if (st.hit_phi0.w < -500.0) {
        return;
    }
    st.walk_accum.x += st.walk_val_rng.x;
    st.walk_accum.w += 1.0;
    g_wos_states[idx] = st;
}

[shader("compute")]
[numthreads(8, 8, 1)]
void wos_shade(uint3 tid : SV_DispatchThreadID) {
    if (tid.x >= g_wparams.width || tid.y >= g_wparams.height) {
        return;
    }
    uint idx = tid.y * g_wparams.width + tid.x;
    WosPixelState st = g_wos_states[idx];

    // Deep charcoal background (#0B0E14 in sRGB ~ 0.0038 linear)
    float3 bg_col = float3(0.0038, 0.0052, 0.0085);
    float3 fresh_rgb = bg_col;

    if (st.hit_phi0.w >= -500.0) {
        float3 hit = st.hit_phi0.xyz;
        float phi0 = st.hit_phi0.w;
        float u_scalar = st.walk_accum.x / max(st.walk_accum.w, 1.0);
        float dist_fade = smoothstep(1.80, 0.90, length(hit));
        float3 field_col = magma_colormap(u_scalar * (phi0 < 0.0 ? 1.12 : 0.95));

        // Crisp thin equipotential contour lines radiating smoothly outward
        float contour = abs(frac(phi0 * 18.0 + 0.5) - 0.5);
        float contour_line = smoothstep(0.055, 0.012, contour) * 0.22;
        float zero_iso = smoothstep(0.012, 0.0015, abs(phi0));

        float3 slice_rgb = field_col
            + float3(0.95, 0.85, 0.72) * contour_line
            + float3(1.0, 0.96, 0.86) * (zero_iso * 0.75);
        fresh_rgb = lerp(bg_col, slice_rgb, dist_fade);
    }

    float3 final_rgb = fresh_rgb;
    if (g_wparams.accum_count > 1u) {
        float4 prev = g_accum_prev.Load(int3(tid.xy, 0));
        float w_new = 1.0 / float(g_wparams.accum_count);
        final_rgb = lerp(prev.rgb, fresh_rgb, w_new);
    }
    g_accum_curr.Store(tid.xy, float4(final_rgb, 1.0));
}
