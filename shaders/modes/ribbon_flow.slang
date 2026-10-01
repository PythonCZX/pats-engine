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

struct RibbonVSOut {
    float4 pos : SV_Position;
    float3 world_pos : TEXCOORD0;
    float3 tangent : TEXCOORD1;
    float2 uv : TEXCOORD2;
    float speed : TEXCOORD3;
    float curvature : TEXCOORD4;
    float life_alpha : TEXCOORD5;
};

[shader("vertex")]
RibbonVSOut vs_ribbon(uint vid : SV_VertexID, uint iid : SV_InstanceID) {
    RibbonVSOut o;
    uint seg = vid >> 1u;          // 0..7
    float side = ((vid & 1u) == 0u) ? -1.0 : 1.0;

    ParticleState st = g_render_states[iid];
    ParticleTrail tr = g_render_trails[iid];

    float3 p = tr.pts[seg].xyz;
    float3 p_prev = tr.pts[max(int(seg) - 1, 0)].xyz;
    float3 p_next = tr.pts[min(int(seg) + 1, 7)].xyz;
    float3 tangent = p_prev - p_next;
    float t_len = length(tangent);
    tangent = (t_len > 1e-6) ? (tangent / t_len) : float3(1.0, 0.0, 0.0);

    float3 view_dir = normalize(g_rparams.cam_pos.xyz - p);
    float3 side_vec = cross(tangent, view_dir);
    float sv_len = length(side_vec);
    side_vec = (sv_len > 1e-6) ? (side_vec / sv_len) : float3(0.0, 1.0, 0.0);

    float along = float(seg) / 7.0;
    float taper = sin(clamp(along, 0.02, 0.98) * 3.14159265);
    float age_fade = clamp(st.pos_age.w / 0.15, 0.0, 1.0) * clamp((g_rparams.max_age - st.pos_age.w) / 0.25, 0.0, 1.0);
    float seg_len = length(tr.pts[0].xyz - tr.pts[7].xyz);
    float valid_len = (seg_len < 0.22) ? 1.0 : 0.0;
    float half_w = g_rparams.ribbon_width * taper * (0.35 + 0.65 * age_fade) * valid_len;

    float3 world_pos = p + side_vec * (side * half_w);
    o.pos = mul(g_rparams.view_proj, float4(world_pos, 1.0));
    o.world_pos = world_pos;
    o.tangent = tangent;
    o.uv = float2(along, 0.5 + 0.5 * side);
    o.speed = st.vel_speed.w;
    o.curvature = tr.pts[seg].w;
    o.life_alpha = taper * age_fade;
    return o;
}

[shader("fragment")]
float4 fs_ribbon(RibbonVSOut inp) : SV_Target0 {
    float3 V = normalize(g_rparams.cam_pos.xyz - inp.world_pos);
    float3 T = normalize(inp.tangent);
    float3 L1 = normalize(float3(0.6, 0.8, 0.5));
    float3 L2 = normalize(float3(-0.7, 0.3, -0.6));

    // Kajiya-Kay anisotropic silk speculars
    float3 H1 = normalize(L1 + V);
    float t_dot_h1 = dot(T, H1);
    float sin_th1 = sqrt(max(1.0 - t_dot_h1 * t_dot_h1, 0.0));
    float spec1 = pow(sin_th1, 48.0) * 0.95;

    float3 H2 = normalize(L2 + V);
    float t_dot_h2 = dot(T, H2);
    float sin_th2 = sqrt(max(1.0 - t_dot_h2 * t_dot_h2, 0.0));
    float spec2 = pow(sin_th2, 24.0) * 0.45;

    float t_dot_l = dot(T, L1);
    float diff = sqrt(max(1.0 - t_dot_l * t_dot_l, 0.0));

    // Curvature-mapped silk palette: electric cyan (#00E5FF) on smooth surfaces -> warm amber/gold (#FFB300) on ridges
    // Curvature ramp
    float curv_t = clamp(
        smoothstep(0.910, 0.9990, abs(inp.curvature)) * 0.78 + smoothstep(0.25, 0.96, inp.curvature) * 0.28,
        0.0,
        1.0
    );
    float speed_t = clamp(inp.speed * 0.45, 0.0, 1.0);
    float3 cyan = float3(0.0, 0.85, 1.0);
    float3 amber = float3(1.0, 0.56, 0.02);
    float3 base_col = lerp(cyan, amber, curv_t);

    float edge = 1.0 - abs(inp.uv.y * 2.0 - 1.0);
    float core = smoothstep(0.0, 0.42, edge);

    float3 col = base_col * (0.10 + 0.50 * diff)
        + lerp(base_col, float3(1.0, 0.96, 0.88), 0.45) * (spec1 * 0.36)
        + base_col * (spec2 * 0.28)
        + base_col * (0.14 * (0.4 + 0.6 * speed_t) * core);

    float alpha = clamp(inp.life_alpha * core, 0.0, 1.0);
    if (alpha < 0.02) {
        discard;
    }
    return float4(col * alpha, alpha);
}
