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

