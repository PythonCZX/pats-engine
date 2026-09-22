module pat_sdf;

public struct TorusPrimitive {
    public float4 center_majorR;   // xyz = torus center, w = major radius R
    public float4 axis_minorR;     // xyz = unit symmetry axis, w = minor radius r (signed)
    public float4 normal_weight;   // xyz = oriented point normal, w = KDE kernel bandwidth h
    public float4 meta;            // x = sign/curvature flag, yzw = albedo / auxiliary
};

public struct BVHNode {
    public float4 aabb_min_left;   // xyz = AABB min, w = asfloat(left_or_prim_start)
    public float4 aabb_max_right;  // xyz = AABB max, w = asfloat(right_or_prim_count_encoded)
};

public struct QueryInput {
    public float4 pos_pad;         // xyz = query position, w = unused
};

public struct QueryOutput {
    public float4 grad_sdf;        // xyz = gradient, w = signed distance phi(x)
};

public struct EvalConfig {
    public uint num_queries;
    public uint num_tori;
    public uint num_nodes;
    public float lambda_scale;
    public float h_max;
    public uint k_neighbors;
    public uint pad0;
    public uint pad1;
};

[[vk::binding(0, 0)]] ConstantBuffer<EvalConfig> g_cfg;
[[vk::binding(1, 0)]] StructuredBuffer<TorusPrimitive> g_tori;
[[vk::binding(2, 0)]] StructuredBuffer<BVHNode> g_bvh_nodes;
[[vk::binding(3, 0)]] StructuredBuffer<float4> g_points_h;
[[vk::binding(4, 0)]] StructuredBuffer<QueryInput> g_queries;
[[vk::binding(5, 0)]] RWStructuredBuffer<QueryOutput> g_outputs;
[[vk::binding(6, 0)]] RWStructuredBuffer<Atomic<uint>> g_counters;

// Stub entry point for Phase 1 pre-implementation setup:
// returns sentinel 0 until the real LBVH + Torus SDF kernel is implemented.
[shader("compute")]
[numthreads(64, 1, 1)]
void eval_sdf_batch(uint3 tid : SV_DispatchThreadID) {
    uint idx = tid.x;
    if (idx >= g_cfg.num_queries) {
        return;
    }
    g_counters[0].add(1u);
    QueryOutput out_val;
    out_val.grad_sdf = float4(0.0, 0.0, 0.0, 0.0);
    g_outputs[idx] = out_val;
}
