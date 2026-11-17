module pat_sdf;

public struct TorusPrimitive {
    public float4 center_majorR;   // xyz = torus center, w = major radius R
    public float4 axis_minorR;     // xyz = unit symmetry axis, w = minor radius r (signed)
    public float4 normal_weight;   // xyz = oriented point normal, w = KDE kernel bandwidth h
    public float4 meta;            // x = curvature scalar, yzw = RGB albedo
};

public struct BVHNode {
    public float3 aabb_min;
    public uint left_or_start;
    public float3 aabb_max;
    public uint right_or_count;    // bit 31 set => leaf with (right_or_count & 0x7FFFFFFFu) items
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

public struct SDFSample {
    public float phi;
    public float3 grad;
    public float3 color;
    public float curvature;
};

static const uint PAT_MAX_K = 24u;
static const uint PAT_STACK_CAP = 48u;
static const uint PAT_LEAF_BIT = 0x80000000u;

float point_aabb_dist_sq(float3 p, float3 bmin, float3 bmax) {
    float3 c = clamp(p, bmin, bmax);
    float3 d = p - c;
    return dot(d, d);
}

void torus_sdf_and_grad(float3 q, TorusPrimitive t, out float gz, out float3 grad_g) {
    float3 center = t.center_majorR.xyz;
    float R = t.center_majorR.w;
    float3 axis = t.axis_minorR.xyz;
    float r_signed = t.axis_minorR.w;
    float s = (r_signed >= 0.0) ? 1.0 : -1.0;
    float r_abs = abs(r_signed);

    float3 r_vec = q - center;
    if (abs(R) < 1e-5) {
        // Degenerate torus (umbilic/sphere point): evaluate exact sphere SDF without axis singularity.
        float r_len = length(r_vec);
        gz = s * (r_len - r_abs);
        grad_g = (r_len > 1e-7) ? (s * (r_vec / r_len)) : float3(0.0, 1.0, 0.0) * s;
        return;
    }

    float proj = dot(r_vec, axis);
    float3 r_perp = r_vec - proj * axis;
    float v = length(r_perp);
    float u0 = v - R;
    float u_len = sqrt(u0 * u0 + proj * proj);
    gz = s * (u_len - r_abs);

    if (u_len > 1e-7) {
        float inv_u = 1.0 / u_len;
        float3 v_dir = (v > 1e-7) ? (r_perp / v) : float3(0.0, 0.0, 0.0);
        grad_g = s * ((u0 * inv_u) * v_dir + (proj * inv_u) * axis);
    } else {
        grad_g = float3(0.0, 0.0, 0.0);
    }
}

public SDFSample eval_pat_sdf(
    float3 q,
    StructuredBuffer<TorusPrimitive> tori,
    StructuredBuffer<BVHNode> bvh_nodes,
    StructuredBuffer<float4> points_h,
    uint num_nodes,
    float lambda_scale,
    uint k_neighbors
) {
    SDFSample result;
    result.phi = 0.0;
    result.grad = float3(0.0, 1.0, 0.0);
    result.color = float3(0.5, 0.5, 0.5);
    result.curvature = 0.0;

    if (num_nodes == 0u) {
        return result;
    }

    uint k = min(max(k_neighbors, 1u), PAT_MAX_K);
    uint best_idx[PAT_MAX_K];
    float best_dist_sq[PAT_MAX_K];
    uint count = 0u;
    uint max_slot = 0u;
    float kth_dist_sq = 1e30;

    uint stack[PAT_STACK_CAP];
    float stack_d2[PAT_STACK_CAP];
    int sp = 0;
    BVHNode root_node = bvh_nodes[0u];
    stack[sp] = 0u;
    stack_d2[sp] = point_aabb_dist_sq(q, root_node.aabb_min, root_node.aabb_max);
    sp++;

    while (sp > 0) {
        sp--;
        uint node_idx = stack[sp];
        float node_d2 = stack_d2[sp];

        if (count < k || node_d2 < kth_dist_sq) {
            BVHNode node = bvh_nodes[node_idx];

            if ((node.right_or_count & PAT_LEAF_BIT) != 0u) {
                uint start = node.left_or_start;
                uint prim_count = node.right_or_count & 0x7FFFFFFFu;
                for (uint i = 0u; i < prim_count; ++i) {
                    uint pid = start + i;
                    float3 p = points_h[pid].xyz;
                    float3 diff = q - p;
                    float d2 = dot(diff, diff);

                    if (count < k) {
                        best_idx[count] = pid;
                        best_dist_sq[count] = d2;
                        if (count == 0u || d2 > best_dist_sq[max_slot]) {
                            max_slot = count;
                            kth_dist_sq = d2;
                        }
                        count++;
                    } else if (d2 < kth_dist_sq) {
                        best_idx[max_slot] = pid;
                        best_dist_sq[max_slot] = d2;
                        uint new_max_slot = 0u;
                        float new_max_d2 = best_dist_sq[0];
                        for (uint j = 1u; j < k; ++j) {
                            if (best_dist_sq[j] > new_max_d2) {
                                new_max_d2 = best_dist_sq[j];
                                new_max_slot = j;
                            }
                        }
                        max_slot = new_max_slot;
                        kth_dist_sq = new_max_d2;
                    }
                }
            } else {
                uint left_idx = node.left_or_start;
                uint right_idx = node.right_or_count;
                BVHNode ln = bvh_nodes[left_idx];
                BVHNode rn = bvh_nodes[right_idx];
                float d2_l = point_aabb_dist_sq(q, ln.aabb_min, ln.aabb_max);
                float d2_r = point_aabb_dist_sq(q, rn.aabb_min, rn.aabb_max);

                if (d2_l < d2_r) {
                    if ((count < k || d2_r < kth_dist_sq) && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = right_idx;
                        stack_d2[sp] = d2_r;
                        sp++;
                    }
                    if ((count < k || d2_l < kth_dist_sq) && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = left_idx;
                        stack_d2[sp] = d2_l;
                        sp++;
                    }
                } else {
                    if ((count < k || d2_l < kth_dist_sq) && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = left_idx;
                        stack_d2[sp] = d2_l;
                        sp++;
                    }
                    if ((count < k || d2_r < kth_dist_sq) && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = right_idx;
                        stack_d2[sp] = d2_r;
                        sp++;
                    }
                }
            }
        }
    }

    if (count == 0u) {
        return result;
    }

    float min_d2 = best_dist_sq[0];
    float max_d2 = best_dist_sq[0];
    for (uint i = 1u; i < count; ++i) {
        min_d2 = min(min_d2, best_dist_sq[i]);
        max_d2 = max(max_d2, best_dist_sq[i]);
    }
    float d_min = sqrt(max(min_d2, 0.0));
    float d_max = sqrt(max(max_d2, 0.0));
    float shift = max(0.5 * d_max, 1e-5);
    float lam = lambda_scale * (64.0 / shift);

    float g_sum = 0.0;
    float3 grad_term_sum = float3(0.0, 0.0, 0.0);
    float3 r_hat_sum = float3(0.0, 0.0, 0.0);
    float3 color_sum = float3(0.0, 0.0, 0.0);
    float curv_sum = 0.0;
    float w_sum = 0.0;

    for (uint i = 0u; i < count; ++i) {
        uint pid = best_idx[i];
        float3 p_i = points_h[pid].xyz;
        float3 diff = q - p_i;
        float d = sqrt(max(best_dist_sq[i], 0.0));
        // Shifting exponent by d_min cancels identically in normalized blend & avoids f32 underflow.
        float w = exp(-lam * max(d - d_min, 0.0));
        float3 r_hat = (d > 1e-7) ? (diff / d) : float3(0.0, 0.0, 0.0);

        TorusPrimitive t = tori[pid];
        float gz;
        float3 grad_g;
        torus_sdf_and_grad(q, t, gz, grad_g);

        g_sum += w * gz;
        grad_term_sum += w * (grad_g - lam * r_hat * gz);
        r_hat_sum += w * r_hat;
        color_sum += w * t.meta.yzw;
        curv_sum += w * t.meta.x;
        w_sum += w;
    }

    float inv_w = 1.0 / max(w_sum, 1e-12);
    float dist = g_sum * inv_w;
    float3 A = grad_term_sum * inv_w;
    float3 B = (lam * r_hat_sum) * inv_w;

    result.phi = dist;
    result.grad = A + dist * B;
    result.color = color_sum * inv_w;
    result.curvature = curv_sum * inv_w;
    return result;
}

public float eval_pat_1nn_dist(
    float3 q,
    StructuredBuffer<BVHNode> bvh_nodes,
    StructuredBuffer<float4> points_h,
    uint num_nodes
) {
    if (num_nodes == 0u) {
        return 1.0;
    }
    uint stack[PAT_STACK_CAP];
    float stack_d2[PAT_STACK_CAP];
    int sp = 0;
    BVHNode root = bvh_nodes[0u];
    stack[sp] = 0u;
    stack_d2[sp] = point_aabb_dist_sq(q, root.aabb_min, root.aabb_max);
    sp++;

    float best_d2 = 1e30;
    while (sp > 0) {
        sp--;
        uint node_idx = stack[sp];
        float node_d2 = stack_d2[sp];
        if (node_d2 < best_d2) {
            BVHNode node = bvh_nodes[node_idx];
            if ((node.right_or_count & PAT_LEAF_BIT) != 0u) {
                uint start = node.left_or_start;
                uint prim_count = node.right_or_count & 0x7FFFFFFFu;
                for (uint i = 0u; i < prim_count; ++i) {
                    float3 diff = q - points_h[start + i].xyz;
                    best_d2 = min(best_d2, dot(diff, diff));
                }
            } else {
                uint left_idx = node.left_or_start;
                uint right_idx = node.right_or_count;
                BVHNode ln = bvh_nodes[left_idx];
                BVHNode rn = bvh_nodes[right_idx];
                float d2_l = point_aabb_dist_sq(q, ln.aabb_min, ln.aabb_max);
                float d2_r = point_aabb_dist_sq(q, rn.aabb_min, rn.aabb_max);
                if (d2_l < d2_r) {
                    if (d2_r < best_d2 && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = right_idx;
                        stack_d2[sp] = d2_r;
                        sp++;
                    }
                    if (d2_l < best_d2 && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = left_idx;
                        stack_d2[sp] = d2_l;
                        sp++;
                    }
                } else {
                    if (d2_l < best_d2 && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = left_idx;
                        stack_d2[sp] = d2_l;
                        sp++;
                    }
                    if (d2_r < best_d2 && sp < int(PAT_STACK_CAP)) {
                        stack[sp] = right_idx;
                        stack_d2[sp] = d2_r;
                        sp++;
                    }
                }
            }
        }
    }
    return sqrt(max(best_d2, 0.0));
}

[[vk::binding(10, 0)]] ConstantBuffer<EvalConfig> g_cfg;
[[vk::binding(11, 0)]] StructuredBuffer<TorusPrimitive> g_tori;
[[vk::binding(12, 0)]] StructuredBuffer<BVHNode> g_bvh_nodes;
[[vk::binding(13, 0)]] StructuredBuffer<float4> g_points_h;
[[vk::binding(14, 0)]] StructuredBuffer<QueryInput> g_queries;
[[vk::binding(15, 0)]] RWStructuredBuffer<QueryOutput> g_outputs;
[[vk::binding(16, 0)]] RWStructuredBuffer<Atomic<uint>> g_counters;

[shader("compute")]
[numthreads(64, 1, 1)]
void eval_sdf_batch(uint3 tid : SV_DispatchThreadID) {
    uint idx = tid.x;
    if (idx >= g_cfg.num_queries) {
        return;
    }
    float3 q = g_queries[idx].pos_pad.xyz;
    SDFSample s = eval_pat_sdf(
        q,
        g_tori,
        g_bvh_nodes,
        g_points_h,
        g_cfg.num_nodes,
        g_cfg.lambda_scale,
        g_cfg.k_neighbors
    );
    g_counters[0].add(1u);
    QueryOutput out_val;
    out_val.grad_sdf = float4(s.grad, s.phi);
    g_outputs[idx] = out_val;
}
