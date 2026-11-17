struct EvalConfig_std140_0
{
    @align(16) num_queries_0 : u32,
    @align(4) num_tori_0 : u32,
    @align(8) num_nodes_0 : u32,
    @align(4) lambda_scale_0 : f32,
    @align(16) h_max_0 : f32,
    @align(4) k_neighbors_0 : u32,
    @align(8) pad0_0 : u32,
    @align(4) pad1_0 : u32,
};

@binding(10) @group(0) var<uniform> g_cfg_0 : EvalConfig_std140_0;
struct QueryInput_std430_0
{
    @align(16) pos_pad_0 : vec4<f32>,
};

@binding(14) @group(0) var<storage, read> g_queries_0 : array<QueryInput_std430_0>;

struct TorusPrimitive_std430_0
{
    @align(16) center_majorR_0 : vec4<f32>,
    @align(16) axis_minorR_0 : vec4<f32>,
    @align(16) normal_weight_0 : vec4<f32>,
    @align(16) meta_0 : vec4<f32>,
};

@binding(11) @group(0) var<storage, read> g_tori_0 : array<TorusPrimitive_std430_0>;

struct BVHNode_std430_0
{
    @align(16) aabb_min_0 : vec3<f32>,
    @align(4) left_or_start_0 : u32,
    @align(16) aabb_max_0 : vec3<f32>,
    @align(4) right_or_count_0 : u32,
};

@binding(12) @group(0) var<storage, read> g_bvh_nodes_0 : array<BVHNode_std430_0>;

@binding(13) @group(0) var<storage, read> g_points_h_0 : array<vec4<f32>>;

@binding(16) @group(0) var<storage, read_write> g_counters_0 : array<atomic<u32>>;

struct QueryOutput_std430_0
{
    @align(16) grad_sdf_0 : vec4<f32>,
};

@binding(15) @group(0) var<storage, read_write> g_outputs_0 : array<QueryOutput_std430_0>;

fn point_aabb_dist_sq_0( p_0 : vec3<f32>,  bmin_0 : vec3<f32>,  bmax_0 : vec3<f32>) -> f32
{
    var d_0 : vec3<f32> = p_0 - clamp(p_0, bmin_0, bmax_0);
    return dot(d_0, d_0);
}

fn torus_sdf_and_grad_0( q_0 : vec3<f32>,  t_0 : ptr<function, TorusPrimitive_std430_0>,  gz_0 : ptr<function, f32>,  grad_g_0 : ptr<function, vec3<f32>>)
{
    var center_0 : vec3<f32> = (*t_0).center_majorR_0.xyz;
    var R_0 : f32 = (*t_0).center_majorR_0.w;
    var axis_0 : vec3<f32> = (*t_0).axis_minorR_0.xyz;
    var r_signed_0 : f32 = (*t_0).axis_minorR_0.w;
    var s_0 : f32;
    if((r_signed_0 >= 0.0f))
    {
        s_0 = 1.0f;
    }
    else
    {
        s_0 = -1.0f;
    }
    var r_abs_0 : f32 = abs(r_signed_0);
    var r_vec_0 : vec3<f32> = q_0 - center_0;
    var v_dir_0 : vec3<f32>;
    if(((abs(R_0)) < 9.9999997473787516e-06f))
    {
        var r_len_0 : f32 = length(r_vec_0);
        (*gz_0) = s_0 * (r_len_0 - r_abs_0);
        if((r_len_0 > 1.00000001168609742e-07f))
        {
            v_dir_0 = vec3<f32>(s_0) * (r_vec_0 / vec3<f32>(r_len_0));
        }
        else
        {
            v_dir_0 = vec3<f32>(0.0f, 1.0f, 0.0f) * vec3<f32>(s_0);
        }
        (*grad_g_0) = v_dir_0;
        return;
    }
    var proj_0 : f32 = dot(r_vec_0, axis_0);
    var r_perp_0 : vec3<f32> = r_vec_0 - vec3<f32>(proj_0) * axis_0;
    var v_0 : f32 = length(r_perp_0);
    var u0_0 : f32 = v_0 - R_0;
    var u_len_0 : f32 = sqrt(u0_0 * u0_0 + proj_0 * proj_0);
    (*gz_0) = s_0 * (u_len_0 - r_abs_0);
    if((u_len_0 > 1.00000001168609742e-07f))
    {
        var inv_u_0 : f32 = 1.0f / u_len_0;
        if((v_0 > 1.00000001168609742e-07f))
        {
            v_dir_0 = r_perp_0 / vec3<f32>(v_0);
        }
        else
        {
            v_dir_0 = vec3<f32>(0.0f, 0.0f, 0.0f);
        }
        (*grad_g_0) = vec3<f32>(s_0) * (vec3<f32>((u0_0 * inv_u_0)) * v_dir_0 + vec3<f32>((proj_0 * inv_u_0)) * axis_0);
    }
    else
    {
        (*grad_g_0) = vec3<f32>(0.0f, 0.0f, 0.0f);
    }
    return;
}

struct SDFSample_0
{
     phi_0 : f32,
     grad_0 : vec3<f32>,
     color_0 : vec3<f32>,
     curvature_0 : f32,
};

fn eval_pat_sdf_0( _S1 : vec3<f32>,  _S2 : u32,  _S3 : f32,  _S4 : u32) -> SDFSample_0
{
    var kth_dist_sq_0 : f32;
    var kth_dist_sq_1 : f32;
    var max_slot_0 : u32;
    var result_0 : SDFSample_0;
    result_0.phi_0 = 0.0f;
    result_0.grad_0 = vec3<f32>(0.0f, 1.0f, 0.0f);
    result_0.color_0 = vec3<f32>(0.5f, 0.5f, 0.5f);
    result_0.curvature_0 = 0.0f;
    if(_S2 == u32(0))
    {
        return result_0;
    }
    var _S5 : u32 = min(max(_S4, u32(1)), u32(24));
    var best_idx_0 : array<u32, i32(24)>;
    var best_dist_sq_0 : array<f32, i32(24)>;
    var root_node_0 : BVHNode_std430_0 = g_bvh_nodes_0[u32(0)];
    var stack_0 : array<u32, i32(48)>;
    stack_0[i32(0)] = u32(0);
    var stack_d2_0 : array<f32, i32(48)>;
    stack_d2_0[i32(0)] = point_aabb_dist_sq_0(_S1, root_node_0.aabb_min_0, root_node_0.aabb_max_0);
    var kth_dist_sq_2 : f32 = 1.00000001504746622e+30f;
    var max_slot_1 : u32 = u32(0);
    var sp_0 : i32 = i32(1);
    var count_0 : u32 = u32(0);
    loop
    {
        if((sp_0 > i32(0)))
        {
        }
        else
        {
            break;
        }
        var sp_1 : i32 = sp_0 - i32(1);
        var node_idx_0 : u32 = stack_0[sp_1];
        var node_d2_0 : f32 = stack_d2_0[sp_1];
        var _S6 : bool = (count_0 < _S5);
        var _S7 : bool;
        if(_S6)
        {
            _S7 = true;
        }
        else
        {
            _S7 = (node_d2_0 < kth_dist_sq_2);
        }
        var count_1 : u32;
        var max_slot_2 : u32;
        var sp_2 : i32;
        if(_S7)
        {
            var node_0 : BVHNode_std430_0 = g_bvh_nodes_0[node_idx_0];
            var _S8 : bool;
            if((((node_0.right_or_count_0) & (u32(2147483648)))) != u32(0))
            {
                var _S9 : u32 = ((node_0.right_or_count_0) & (u32(2147483647)));
                max_slot_0 = max_slot_1;
                kth_dist_sq_0 = kth_dist_sq_2;
                var i_0 : u32 = u32(0);
                count_1 = count_0;
                loop
                {
                    if((i_0 < _S9))
                    {
                    }
                    else
                    {
                        break;
                    }
                    var pid_0 : u32 = node_0.left_or_start_0 + i_0;
                    var diff_0 : vec3<f32> = _S1 - g_points_h_0[pid_0].xyz;
                    var d2_0 : f32 = dot(diff_0, diff_0);
                    if((count_1 < _S5))
                    {
                        best_idx_0[count_1] = pid_0;
                        best_dist_sq_0[count_1] = d2_0;
                        if(count_1 == u32(0))
                        {
                            _S8 = true;
                        }
                        else
                        {
                            _S8 = (d2_0 > (best_dist_sq_0[max_slot_0]));
                        }
                        if(_S8)
                        {
                            max_slot_2 = count_1;
                            kth_dist_sq_1 = d2_0;
                        }
                        else
                        {
                            max_slot_2 = max_slot_0;
                            kth_dist_sq_1 = kth_dist_sq_0;
                        }
                        count_1 = count_1 + u32(1);
                    }
                    else
                    {
                        if((d2_0 < kth_dist_sq_0))
                        {
                            best_idx_0[max_slot_0] = pid_0;
                            best_dist_sq_0[max_slot_0] = d2_0;
                            kth_dist_sq_1 = best_dist_sq_0[i32(0)];
                            max_slot_2 = u32(0);
                            var j_0 : u32 = u32(1);
                            loop
                            {
                                if((j_0 < _S5))
                                {
                                }
                                else
                                {
                                    break;
                                }
                                var _S10 : u32 = j_0;
                                if(((best_dist_sq_0[_S10]) > kth_dist_sq_1))
                                {
                                    kth_dist_sq_1 = best_dist_sq_0[_S10];
                                    max_slot_2 = j_0;
                                }
                                j_0 = j_0 + u32(1);
                            }
                        }
                        else
                        {
                            max_slot_2 = max_slot_0;
                            kth_dist_sq_1 = kth_dist_sq_0;
                        }
                    }
                    var i_1 : u32 = i_0 + u32(1);
                    max_slot_0 = max_slot_2;
                    kth_dist_sq_0 = kth_dist_sq_1;
                    i_0 = i_1;
                }
                kth_dist_sq_1 = kth_dist_sq_0;
                max_slot_2 = max_slot_0;
                sp_2 = sp_1;
            }
            else
            {
                var ln_0 : BVHNode_std430_0 = g_bvh_nodes_0[node_0.left_or_start_0];
                var rn_0 : BVHNode_std430_0 = g_bvh_nodes_0[node_0.right_or_count_0];
                var d2_l_0 : f32 = point_aabb_dist_sq_0(_S1, ln_0.aabb_min_0, ln_0.aabb_max_0);
                var d2_r_0 : f32 = point_aabb_dist_sq_0(_S1, rn_0.aabb_min_0, rn_0.aabb_max_0);
                var sp_3 : i32;
                var _S11 : bool;
                var _S12 : bool;
                var _S13 : bool;
                if((d2_l_0 < d2_r_0))
                {
                    if(_S6)
                    {
                        _S8 = true;
                    }
                    else
                    {
                        _S8 = (d2_r_0 < kth_dist_sq_2);
                    }
                    if(_S8)
                    {
                        _S11 = (sp_1 < i32(48));
                    }
                    else
                    {
                        _S11 = false;
                    }
                    if(_S11)
                    {
                        stack_0[sp_1] = node_0.right_or_count_0;
                        stack_d2_0[sp_1] = d2_r_0;
                        sp_2 = sp_1 + i32(1);
                    }
                    else
                    {
                        sp_2 = sp_1;
                    }
                    if(_S6)
                    {
                        _S12 = true;
                    }
                    else
                    {
                        _S12 = (d2_l_0 < kth_dist_sq_2);
                    }
                    if(_S12)
                    {
                        _S13 = (sp_2 < i32(48));
                    }
                    else
                    {
                        _S13 = false;
                    }
                    if(_S13)
                    {
                        stack_0[sp_2] = node_0.left_or_start_0;
                        stack_d2_0[sp_2] = d2_l_0;
                        sp_3 = sp_2 + i32(1);
                    }
                    else
                    {
                        sp_3 = sp_2;
                    }
                    sp_2 = sp_3;
                }
                else
                {
                    if(_S6)
                    {
                        _S8 = true;
                    }
                    else
                    {
                        _S8 = (d2_l_0 < kth_dist_sq_2);
                    }
                    if(_S8)
                    {
                        _S11 = (sp_1 < i32(48));
                    }
                    else
                    {
                        _S11 = false;
                    }
                    if(_S11)
                    {
                        stack_0[sp_1] = node_0.left_or_start_0;
                        stack_d2_0[sp_1] = d2_l_0;
                        sp_2 = sp_1 + i32(1);
                    }
                    else
                    {
                        sp_2 = sp_1;
                    }
                    if(_S6)
                    {
                        _S12 = true;
                    }
                    else
                    {
                        _S12 = (d2_r_0 < kth_dist_sq_2);
                    }
                    if(_S12)
                    {
                        _S13 = (sp_2 < i32(48));
                    }
                    else
                    {
                        _S13 = false;
                    }
                    if(_S13)
                    {
                        stack_0[sp_2] = node_0.right_or_count_0;
                        stack_d2_0[sp_2] = d2_r_0;
                        sp_3 = sp_2 + i32(1);
                    }
                    else
                    {
                        sp_3 = sp_2;
                    }
                    sp_2 = sp_3;
                }
                kth_dist_sq_1 = kth_dist_sq_2;
                max_slot_2 = max_slot_1;
                count_1 = count_0;
            }
        }
        else
        {
            kth_dist_sq_1 = kth_dist_sq_2;
            max_slot_2 = max_slot_1;
            sp_2 = sp_1;
            count_1 = count_0;
        }
        kth_dist_sq_2 = kth_dist_sq_1;
        max_slot_1 = max_slot_2;
        sp_0 = sp_2;
        count_0 = count_1;
    }
    if(count_0 == u32(0))
    {
        return result_0;
    }
    kth_dist_sq_0 = best_dist_sq_0[i32(0)];
    kth_dist_sq_1 = best_dist_sq_0[i32(0)];
    max_slot_0 = u32(1);
    loop
    {
        if((max_slot_0 < count_0))
        {
        }
        else
        {
            break;
        }
        var _S14 : f32 = min(kth_dist_sq_0, best_dist_sq_0[max_slot_0]);
        var _S15 : f32 = max(kth_dist_sq_1, best_dist_sq_0[max_slot_0]);
        var i_2 : u32 = max_slot_0 + u32(1);
        kth_dist_sq_0 = _S14;
        kth_dist_sq_1 = _S15;
        max_slot_0 = i_2;
    }
    var _S16 : f32 = sqrt(max(kth_dist_sq_0, 0.0f));
    var lam_0 : f32 = _S3 * (64.0f / max(0.5f * sqrt(max(kth_dist_sq_1, 0.0f)), 9.9999997473787516e-06f));
    const _S17 : vec3<f32> = vec3<f32>(0.0f, 0.0f, 0.0f);
    max_slot_0 = u32(0);
    var g_sum_0 : f32 = 0.0f;
    var grad_term_sum_0 : vec3<f32> = _S17;
    var r_hat_sum_0 : vec3<f32> = _S17;
    var color_sum_0 : vec3<f32> = _S17;
    var curv_sum_0 : f32 = 0.0f;
    var w_sum_0 : f32 = 0.0f;
    loop
    {
        if((max_slot_0 < count_0))
        {
        }
        else
        {
            break;
        }
        var pid_1 : u32 = best_idx_0[max_slot_0];
        var diff_1 : vec3<f32> = _S1 - g_points_h_0[best_idx_0[max_slot_0]].xyz;
        var d_1 : f32 = sqrt(max(best_dist_sq_0[max_slot_0], 0.0f));
        var w_0 : f32 = exp(- lam_0 * max(d_1 - _S16, 0.0f));
        var r_hat_0 : vec3<f32>;
        if((d_1 > 1.00000001168609742e-07f))
        {
            r_hat_0 = diff_1 / vec3<f32>(d_1);
        }
        else
        {
            r_hat_0 = _S17;
        }
        var _S18 : TorusPrimitive_std430_0 = g_tori_0[pid_1];
        var gz_1 : f32;
        var grad_g_1 : vec3<f32>;
        torus_sdf_and_grad_0(_S1, &(_S18), &(gz_1), &(grad_g_1));
        var g_sum_1 : f32 = g_sum_0 + w_0 * gz_1;
        var _S19 : vec3<f32> = vec3<f32>(w_0);
        var grad_term_sum_1 : vec3<f32> = grad_term_sum_0 + _S19 * (grad_g_1 - vec3<f32>(lam_0) * r_hat_0 * vec3<f32>(gz_1));
        var r_hat_sum_1 : vec3<f32> = r_hat_sum_0 + _S19 * r_hat_0;
        var color_sum_1 : vec3<f32> = color_sum_0 + _S19 * _S18.meta_0.yzw;
        var curv_sum_1 : f32 = curv_sum_0 + w_0 * _S18.meta_0.x;
        var w_sum_1 : f32 = w_sum_0 + w_0;
        max_slot_0 = max_slot_0 + u32(1);
        g_sum_0 = g_sum_1;
        grad_term_sum_0 = grad_term_sum_1;
        r_hat_sum_0 = r_hat_sum_1;
        color_sum_0 = color_sum_1;
        curv_sum_0 = curv_sum_1;
        w_sum_0 = w_sum_1;
    }
    var inv_w_0 : f32 = 1.0f / max(w_sum_0, 9.999999960041972e-13f);
    var dist_0 : f32 = g_sum_0 * inv_w_0;
    var _S20 : vec3<f32> = vec3<f32>(inv_w_0);
    var A_0 : vec3<f32> = grad_term_sum_0 * _S20;
    var B_0 : vec3<f32> = vec3<f32>(lam_0) * r_hat_sum_0 * _S20;
    result_0.phi_0 = dist_0;
    result_0.grad_0 = A_0 + vec3<f32>(dist_0) * B_0;
    result_0.color_0 = color_sum_0 * _S20;
    result_0.curvature_0 = curv_sum_0 * inv_w_0;
    return result_0;
}

struct QueryOutput_0
{
     grad_sdf_0 : vec4<f32>,
};

@compute
@workgroup_size(64, 1, 1)
fn eval_sdf_batch(@builtin(global_invocation_id) tid_0 : vec3<u32>)
{
    var idx_0 : u32 = tid_0.x;
    if((idx_0 >= (g_cfg_0.num_queries_0)))
    {
        return;
    }
    var _S21 : SDFSample_0 = eval_pat_sdf_0(g_queries_0[idx_0].pos_pad_0.xyz, g_cfg_0.num_nodes_0, g_cfg_0.lambda_scale_0, g_cfg_0.k_neighbors_0);
    var _S22 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
    var out_val_0 : QueryOutput_0;
    out_val_0.grad_sdf_0 = vec4<f32>(_S21.grad_0, _S21.phi_0);
    g_outputs_0[idx_0].grad_sdf_0 = out_val_0.grad_sdf_0;
    return;
}

