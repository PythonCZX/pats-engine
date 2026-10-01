import pat_sdf;
import noise;

public struct RibbonParams {
    public float4x4 view_proj;
    public float4 cam_pos;
    public float4 guide_vec;       // xyz = global guide u, w = curl weight gamma
    public uint num_particles;
    public uint num_tori;
    public uint num_nodes;
    public uint k_neighbors;
    public float lambda_scale;
    public float dt;
    public float time;
    public float ribbon_width;
    public float noise_freq;
    public float max_age;
    public uint frame_index;
    public uint pad0;
};

public struct ParticleState {
    public float4 pos_age;         // xyz = position, w = age
    public float4 vel_speed;       // xyz = tangent velocity, w = normalized speed
};

public struct ParticleTrail {
    public float4 pts[8];          // K = 8 trail ring points (pts[0] = head, pts[7] = tail)
};

[[vk::binding(0, 0)]] ConstantBuffer<RibbonParams> g_rparams;
[[vk::binding(1, 0)]] StructuredBuffer<TorusPrimitive> g_tori;
[[vk::binding(2, 0)]] StructuredBuffer<BVHNode> g_bvh_nodes;
[[vk::binding(3, 0)]] StructuredBuffer<float4> g_points_h;
[[vk::binding(4, 0)]] RWStructuredBuffer<ParticleState> g_states;
[[vk::binding(5, 0)]] RWStructuredBuffer<ParticleTrail> g_trails;
[[vk::binding(6, 0)]] RWStructuredBuffer<Atomic<uint>> g_counters;

uint pcg_hash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

float rand01(inout uint rng) {
    rng = pcg_hash(rng);
    return float(rng) * 2.3283064365386963e-10;
}

[shader("compute")]
[numthreads(64, 1, 1)]
void advect_ribbons(uint3 tid : SV_DispatchThreadID) {
    uint pid = tid.x;
    if (pid >= g_rparams.num_particles || g_rparams.num_tori == 0u) {
        return;
    }

    ParticleState st = g_states[pid];
    ParticleTrail tr = g_trails[pid];

    bool need_reset = (g_rparams.frame_index == 0u) || (st.pos_age.w >= g_rparams.max_age) || (st.pos_age.w < 0.0);
    uint local_queries = 0u;

    if (need_reset) {
        uint rng = pcg_hash(pid ^ (g_rparams.frame_index * 1664525u + 1013904223u));
        uint seed_idx = (rng + pid * 2654435761u) % g_rparams.num_tori;
        float3 p0 = g_points_h[seed_idx].xyz;
        float3 jitter = float3(rand01(rng) - 0.5, rand01(rng) - 0.5, rand01(rng) - 0.5) * 0.015;
        float3 p_seed = p0 + jitter;

        SDFSample s = eval_pat_sdf(
            p_seed, g_tori, g_bvh_nodes, g_points_h,
            g_rparams.num_nodes, g_rparams.lambda_scale, g_rparams.k_neighbors
        );
        local_queries++;
        float g_len = max(length(s.grad), 1e-6);
        float3 n = s.grad / g_len;
        p_seed = p_seed - s.phi * n;

        st.pos_age = float4(p_seed, rand01(rng) * (g_rparams.max_age * 0.35));
        st.vel_speed = float4(0.0, 0.0, 0.0, 0.0);
        for (int k = 0; k < 8; ++k) {
            tr.pts[k] = float4(p_seed, s.curvature);
        }
        g_states[pid] = st;
        g_trails[pid] = tr;
        g_counters[0].add(local_queries);
        return;
    }

    float3 x = st.pos_age.xyz;
    SDFSample s0 = eval_pat_sdf(
        x, g_tori, g_bvh_nodes, g_points_h,
        g_rparams.num_nodes, g_rparams.lambda_scale, g_rparams.k_neighbors
    );
    local_queries++;

    float3 n = s0.grad / max(length(s0.grad), 1e-6);
    float3 c = curl_noise(x * g_rparams.noise_freq + float3(0.0, 0.0, g_rparams.time * 0.25));
    float3 c_tan = c - dot(c, n) * n;
    float3 v_tan = cross(n, g_rparams.guide_vec.xyz) + g_rparams.guide_vec.w * c_tan;

    float3 x_pred = x + g_rparams.dt * v_tan;
    SDFSample s1 = eval_pat_sdf(
        x_pred, g_tori, g_bvh_nodes, g_points_h,
        g_rparams.num_nodes, g_rparams.lambda_scale, g_rparams.k_neighbors
    );
    local_queries++;

    float3 n1 = s1.grad / max(length(s1.grad), 1e-6);
    float3 x_new = x_pred - s1.phi * n1;

    // Prevent stray cross-gap ribbon bridges when Newton snap jumps across thin cavities
    if (length(x_new - x) > 0.045 || abs(s1.phi) > 0.07) {
        for (int k = 0; k < 8; ++k) {
            tr.pts[k] = float4(x_new, s1.curvature);
        }
        st.pos_age = float4(x_new, 0.0);
        st.vel_speed = float4(0.0, 0.0, 0.0, 0.0);
    } else {
        for (int k = 7; k >= 1; --k) {
            tr.pts[k] = tr.pts[k - 1];
        }
        tr.pts[0] = float4(x_new, s1.curvature);
        st.pos_age = float4(x_new, st.pos_age.w + g_rparams.dt);
        st.vel_speed = float4(v_tan, length(v_tan));
    }

    g_states[pid] = st;
    g_trails[pid] = tr;
    g_counters[0].add(local_queries);
}

[[vk::binding(0, 1)]] StructuredBuffer<ParticleState> g_render_states;
[[vk::binding(1, 1)]] StructuredBuffer<ParticleTrail> g_render_trails;

