struct WosParams_std140_0
{
    @align(16) cam_pos_0 : vec4<f32>,
    @align(16) cam_fwd_0 : vec4<f32>,
    @align(16) cam_right_0 : vec4<f32>,
    @align(16) cam_up_0 : vec4<f32>,
    @align(16) slice_origin_0 : vec4<f32>,
    @align(16) slice_normal_0 : vec4<f32>,
    @align(16) width_0 : u32,
    @align(4) height_0 : u32,
    @align(8) num_nodes_0 : u32,
    @align(4) k_neighbors_0 : u32,
    @align(16) lambda_scale_0 : f32,
    @align(4) walks_per_pixel_0 : u32,
    @align(8) max_walk_steps_0 : u32,
    @align(4) frame_index_0 : u32,
    @align(16) accum_count_0 : u32,
    @align(4) time_0 : f32,
    @align(8) step_index_0 : u32,
    @align(4) pad1_0 : u32,
};

@binding(0) @group(0) var<uniform> g_wparams_0 : WosParams_std140_0;
@binding(8) @group(0) var<storage, read_write> g_wos_rng_0 : array<u32>;

struct TorusPrimitive_std430_0
{
    @align(16) center_majorR_0 : vec4<f32>,
    @align(16) axis_minorR_0 : vec4<f32>,
    @align(16) normal_weight_0 : vec4<f32>,
    @align(16) meta_0 : vec4<f32>,
};

@binding(1) @group(0) var<storage, read> g_tori_0 : array<TorusPrimitive_std430_0>;

struct BVHNode_std430_0
{
    @align(16) aabb_min_0 : vec3<f32>,
    @align(4) left_or_start_0 : u32,
    @align(16) aabb_max_0 : vec3<f32>,
    @align(4) right_or_count_0 : u32,
};

@binding(2) @group(0) var<storage, read> g_bvh_nodes_0 : array<BVHNode_std430_0>;

@binding(3) @group(0) var<storage, read> g_points_h_0 : array<vec4<f32>>;

@binding(6) @group(0) var<storage, read_write> g_counters_0 : array<atomic<u32>>;

struct WosPixelState_std430_0
{
    @align(16) hit_phi0_0 : vec4<f32>,
    @align(16) walker_active_0 : vec4<f32>,
    @align(16) walk_accum_0 : vec4<f32>,
    @align(16) walk_val_rng_0 : vec4<f32>,
};

@binding(7) @group(0) var<storage, read_write> g_wos_states_0 : array<WosPixelState_std430_0>;

@binding(4) @group(0) var g_accum_prev_0 : texture_2d<f32>;

@binding(5) @group(0) var g_accum_curr_0 : texture_storage_2d<rgba32float, write>;

fn pcg32_0( state_0 : ptr<function, u32>) -> u32
{
    var old_0 : u32 = (*state_0);
    (*state_0) = (*state_0) * u32(747796405) + u32(2891336453);
    var word_0 : u32 = ((((old_0 >> ((((old_0 >> (u32(28)))) + u32(4))))) ^ (old_0))) * u32(277803737);
    return (((word_0 >> (u32(22)))) ^ (word_0));
}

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

fn boundary_scalar_0( x_0 : vec3<f32>,  s_1 : SDFSample_0) -> f32
{
    var n_0 : vec3<f32> = s_1.grad_0 / vec3<f32>(max(length(s_1.grad_0), 9.99999997475242708e-07f));
    return clamp(0.51999998092651367f + 0.34000000357627869f * n_0.y + 0.2199999988079071f * n_0.x + 0.15999999642372131f * s_1.curvature_0, 0.11999999731779099f, 0.98000001907348633f);
}

struct WosPixelState_0
{
     hit_phi0_0 : vec4<f32>,
     walker_active_0 : vec4<f32>,
     walk_accum_0 : vec4<f32>,
     walk_val_rng_0 : vec4<f32>,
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

@compute
@workgroup_size(8, 8, 1)
fn wos_init(@builtin(global_invocation_id) tid_0 : vec3<u32>)
{
    var _S21 : u32 = tid_0.x;
    var _S22 : bool;
    if((_S21 >= (g_wparams_0.width_0)))
    {
        _S22 = true;
    }
    else
    {
        _S22 = ((tid_0.y) >= (g_wparams_0.height_0));
    }
    if(_S22)
    {
        return;
    }
    var _S23 : u32 = tid_0.y;
    var idx_0 : u32 = _S23 * g_wparams_0.width_0 + _S21;
    var _S24 : vec2<f32> = (vec2<f32>(tid_0.xy) + vec2<f32>(0.5f)) / vec2<f32>(f32(g_wparams_0.width_0), f32(g_wparams_0.height_0)) * vec2<f32>(2.0f) - vec2<f32>(1.0f);
    var ndc_0 : vec2<f32> = _S24;
    ndc_0[i32(1)] = - _S24.y;
    var ro_0 : vec3<f32> = g_wparams_0.cam_pos_0.xyz;
    var rd_0 : vec3<f32> = normalize(g_wparams_0.cam_fwd_0.xyz + vec3<f32>(ndc_0.x) * g_wparams_0.cam_right_0.xyz + vec3<f32>(ndc_0.y) * g_wparams_0.cam_up_0.xyz);
    var p0_0 : vec3<f32> = g_wparams_0.slice_origin_0.xyz;
    var pn_0 : vec3<f32> = normalize(g_wparams_0.slice_normal_0.xyz);
    var denom_0 : f32 = dot(rd_0, pn_0);
    var st_0 : WosPixelState_0;
    st_0.hit_phi0_0 = vec4<f32>(0.0f, 0.0f, 0.0f, -999.0f);
    const _S25 : vec4<f32> = vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f);
    st_0.walker_active_0 = _S25;
    st_0.walk_accum_0 = _S25;
    st_0.walk_val_rng_0 = _S25;
    var rng_0 : u32 = _S21 * u32(747796405) + _S23 * u32(2891336453) + g_wparams_0.frame_index_0 * u32(277803737) + u32(1);
    var _S26 : u32 = pcg32_0(&(rng_0));
    var _S27 : u32 = pcg32_0(&(rng_0));
    g_wos_rng_0[idx_0] = rng_0;
    if(((abs(denom_0)) > 9.9999997473787516e-06f))
    {
        var t_1 : f32 = dot(p0_0 - ro_0, pn_0) / denom_0;
        if((t_1 > 0.0f))
        {
            var hit_0 : vec3<f32> = ro_0 + rd_0 * vec3<f32>(t_1);
            if(((length(hit_0)) <= 1.8500000238418579f))
            {
                var _S28 : SDFSample_0 = eval_pat_sdf_0(hit_0, g_wparams_0.num_nodes_0, g_wparams_0.lambda_scale_0, g_wparams_0.k_neighbors_0);
                var _S29 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
                st_0.hit_phi0_0 = vec4<f32>(hit_0, _S28.phi_0);
                st_0.walk_val_rng_0 = vec4<f32>(boundary_scalar_0(hit_0, _S28), 0.0f, 0.0f, 1.0f);
            }
        }
    }
    g_wos_states_0[idx_0].hit_phi0_0 = st_0.hit_phi0_0;
    g_wos_states_0[idx_0].walker_active_0 = st_0.walker_active_0;
    g_wos_states_0[idx_0].walk_accum_0 = st_0.walk_accum_0;
    g_wos_states_0[idx_0].walk_val_rng_0 = st_0.walk_val_rng_0;
    return;
}

fn rand01_0( rng_1 : ptr<function, u32>) -> f32
{
    var _S30 : u32 = pcg32_0(&((*rng_1)));
    return f32(_S30) * 2.32830643653869629e-10f;
}

fn sample_unit_sphere_0( rng_2 : ptr<function, u32>) -> vec3<f32>
{
    var _S31 : f32 = rand01_0(&((*rng_2)));
    var z_0 : f32 = 2.0f * _S31 - 1.0f;
    var _S32 : f32 = rand01_0(&((*rng_2)));
    var phi_1 : f32 = 6.2831854820251465f * _S32;
    var r_0 : f32 = sqrt(max(1.0f - z_0 * z_0, 0.0f));
    return vec3<f32>(r_0 * cos(phi_1), r_0 * sin(phi_1), z_0);
}

@compute
@workgroup_size(8, 8, 1)
fn wos_walk_reset(@builtin(global_invocation_id) tid_1 : vec3<u32>)
{
    var _S33 : u32 = tid_1.x;
    var _S34 : bool;
    if((_S33 >= (g_wparams_0.width_0)))
    {
        _S34 = true;
    }
    else
    {
        _S34 = ((tid_1.y) >= (g_wparams_0.height_0));
    }
    if(_S34)
    {
        return;
    }
    var idx_1 : u32 = tid_1.y * g_wparams_0.width_0 + _S33;
    var st_1 : WosPixelState_0;
    st_1.hit_phi0_0 = g_wos_states_0[idx_1].hit_phi0_0;
    st_1.walker_active_0 = g_wos_states_0[idx_1].walker_active_0;
    st_1.walk_accum_0 = g_wos_states_0[idx_1].walk_accum_0;
    st_1.walk_val_rng_0 = g_wos_states_0[idx_1].walk_val_rng_0;
    if(((st_1.hit_phi0_0.w) < -500.0f))
    {
        return;
    }
    var R0_0 : f32 = abs(st_1.hit_phi0_0.w);
    if((R0_0 < (g_wparams_0.slice_normal_0.w)))
    {
        st_1.walker_active_0 = vec4<f32>(st_1.hit_phi0_0.xyz, 0.0f);
    }
    else
    {
        var rng_3 : u32 = g_wos_rng_0[idx_1];
        var _S35 : vec3<f32> = st_1.hit_phi0_0.xyz;
        var _S36 : vec3<f32> = sample_unit_sphere_0(&(rng_3));
        var x1_0 : vec3<f32> = _S35 + vec3<f32>(R0_0) * _S36;
        g_wos_rng_0[idx_1] = rng_3;
        st_1.walker_active_0 = vec4<f32>(x1_0, 1.0f);
        st_1.walk_val_rng_0[i32(0)] = 0.079999998211860657f;
    }
    g_wos_states_0[idx_1].hit_phi0_0 = st_1.hit_phi0_0;
    g_wos_states_0[idx_1].walker_active_0 = st_1.walker_active_0;
    g_wos_states_0[idx_1].walk_accum_0 = st_1.walk_accum_0;
    g_wos_states_0[idx_1].walk_val_rng_0 = st_1.walk_val_rng_0;
    return;
}

fn eval_pat_1nn_dist_0( _S37 : vec3<f32>,  _S38 : u32) -> f32
{
    if(_S38 == u32(0))
    {
        return 1.0f;
    }
    var root_0 : BVHNode_std430_0 = g_bvh_nodes_0[u32(0)];
    var stack_1 : array<u32, i32(48)>;
    stack_1[i32(0)] = u32(0);
    var stack_d2_1 : array<f32, i32(48)>;
    stack_d2_1[i32(0)] = point_aabb_dist_sq_0(_S37, root_0.aabb_min_0, root_0.aabb_max_0);
    var best_d2_0 : f32 = 1.00000001504746622e+30f;
    var sp_4 : i32 = i32(1);
    loop
    {
        if((sp_4 > i32(0)))
        {
        }
        else
        {
            break;
        }
        var sp_5 : i32 = sp_4 - i32(1);
        var node_idx_1 : u32 = stack_1[sp_5];
        var best_d2_1 : f32;
        var sp_6 : i32;
        if(((stack_d2_1[sp_5]) < best_d2_0))
        {
            var node_1 : BVHNode_std430_0 = g_bvh_nodes_0[node_idx_1];
            if((((node_1.right_or_count_0) & (u32(2147483648)))) != u32(0))
            {
                var _S39 : u32 = ((node_1.right_or_count_0) & (u32(2147483647)));
                best_d2_1 = best_d2_0;
                var i_3 : u32 = u32(0);
                loop
                {
                    if((i_3 < _S39))
                    {
                    }
                    else
                    {
                        break;
                    }
                    var diff_2 : vec3<f32> = _S37 - g_points_h_0[node_1.left_or_start_0 + i_3].xyz;
                    var _S40 : f32 = min(best_d2_1, dot(diff_2, diff_2));
                    var i_4 : u32 = i_3 + u32(1);
                    best_d2_1 = _S40;
                    i_3 = i_4;
                }
                sp_6 = sp_5;
            }
            else
            {
                var ln_1 : BVHNode_std430_0 = g_bvh_nodes_0[node_1.left_or_start_0];
                var rn_1 : BVHNode_std430_0 = g_bvh_nodes_0[node_1.right_or_count_0];
                var d2_l_1 : f32 = point_aabb_dist_sq_0(_S37, ln_1.aabb_min_0, ln_1.aabb_max_0);
                var d2_r_1 : f32 = point_aabb_dist_sq_0(_S37, rn_1.aabb_min_0, rn_1.aabb_max_0);
                var sp_7 : i32;
                var _S41 : bool;
                var _S42 : bool;
                if((d2_l_1 < d2_r_1))
                {
                    if((d2_r_1 < best_d2_0))
                    {
                        _S41 = (sp_5 < i32(48));
                    }
                    else
                    {
                        _S41 = false;
                    }
                    if(_S41)
                    {
                        stack_1[sp_5] = node_1.right_or_count_0;
                        stack_d2_1[sp_5] = d2_r_1;
                        sp_6 = sp_5 + i32(1);
                    }
                    else
                    {
                        sp_6 = sp_5;
                    }
                    if((d2_l_1 < best_d2_0))
                    {
                        _S42 = (sp_6 < i32(48));
                    }
                    else
                    {
                        _S42 = false;
                    }
                    if(_S42)
                    {
                        stack_1[sp_6] = node_1.left_or_start_0;
                        stack_d2_1[sp_6] = d2_l_1;
                        sp_7 = sp_6 + i32(1);
                    }
                    else
                    {
                        sp_7 = sp_6;
                    }
                    sp_6 = sp_7;
                }
                else
                {
                    if((d2_l_1 < best_d2_0))
                    {
                        _S41 = (sp_5 < i32(48));
                    }
                    else
                    {
                        _S41 = false;
                    }
                    if(_S41)
                    {
                        stack_1[sp_5] = node_1.left_or_start_0;
                        stack_d2_1[sp_5] = d2_l_1;
                        sp_6 = sp_5 + i32(1);
                    }
                    else
                    {
                        sp_6 = sp_5;
                    }
                    if((d2_r_1 < best_d2_0))
                    {
                        _S42 = (sp_6 < i32(48));
                    }
                    else
                    {
                        _S42 = false;
                    }
                    if(_S42)
                    {
                        stack_1[sp_6] = node_1.right_or_count_0;
                        stack_d2_1[sp_6] = d2_r_1;
                        sp_7 = sp_6 + i32(1);
                    }
                    else
                    {
                        sp_7 = sp_6;
                    }
                    sp_6 = sp_7;
                }
                best_d2_1 = best_d2_0;
            }
        }
        else
        {
            best_d2_1 = best_d2_0;
            sp_6 = sp_5;
        }
        best_d2_0 = best_d2_1;
        sp_4 = sp_6;
    }
    return sqrt(max(best_d2_0, 0.0f));
}

@compute
@workgroup_size(8, 8, 1)
fn wos_step(@builtin(global_invocation_id) tid_2 : vec3<u32>)
{
    var _S43 : u32 = tid_2.x;
    var _S44 : bool;
    if((_S43 >= (g_wparams_0.width_0)))
    {
        _S44 = true;
    }
    else
    {
        _S44 = ((tid_2.y) >= (g_wparams_0.height_0));
    }
    if(_S44)
    {
        return;
    }
    var idx_2 : u32 = tid_2.y * g_wparams_0.width_0 + _S43;
    var st_2 : WosPixelState_0;
    st_2.hit_phi0_0 = g_wos_states_0[idx_2].hit_phi0_0;
    st_2.walker_active_0 = g_wos_states_0[idx_2].walker_active_0;
    st_2.walk_accum_0 = g_wos_states_0[idx_2].walk_accum_0;
    st_2.walk_val_rng_0 = g_wos_states_0[idx_2].walk_val_rng_0;
    if(((st_2.walker_active_0.w) < 0.5f))
    {
        return;
    }
    var x_1 : vec3<f32> = st_2.walker_active_0.xyz;
    var _S45 : f32 = eval_pat_1nn_dist_0(x_1, g_wparams_0.num_nodes_0);
    var _S46 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
    var eps_0 : f32 = g_wparams_0.slice_normal_0.w;
    if((_S45 < (eps_0 * 2.5f)))
    {
        var _S47 : SDFSample_0 = eval_pat_sdf_0(x_1, g_wparams_0.num_nodes_0, g_wparams_0.lambda_scale_0, g_wparams_0.k_neighbors_0);
        var _S48 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
        var R_1 : f32 = abs(_S47.phi_0);
        if((R_1 < eps_0))
        {
            st_2.walk_val_rng_0[i32(0)] = boundary_scalar_0(x_1, _S47);
            st_2.walker_active_0[i32(3)] = 0.0f;
        }
        else
        {
            var rng_4 : u32 = g_wos_rng_0[idx_2];
            var _S49 : vec3<f32> = sample_unit_sphere_0(&(rng_4));
            var _S50 : vec3<f32> = x_1 + vec3<f32>(R_1) * _S49;
            st_2.walker_active_0.x = _S50.x;
            st_2.walker_active_0.y = _S50.y;
            st_2.walker_active_0.z = _S50.z;
            g_wos_rng_0[idx_2] = rng_4;
        }
    }
    else
    {
        if(((dot(x_1, x_1)) > 9.0f))
        {
            st_2.walk_val_rng_0[i32(0)] = 0.039999999105930328f;
            st_2.walker_active_0[i32(3)] = 0.0f;
        }
        else
        {
            var rng_5 : u32 = g_wos_rng_0[idx_2];
            var _S51 : f32 = _S45 * 0.95999997854232788f;
            var _S52 : vec3<f32> = sample_unit_sphere_0(&(rng_5));
            var _S53 : vec3<f32> = x_1 + vec3<f32>(_S51) * _S52;
            st_2.walker_active_0.x = _S53.x;
            st_2.walker_active_0.y = _S53.y;
            st_2.walker_active_0.z = _S53.z;
            g_wos_rng_0[idx_2] = rng_5;
        }
    }
    g_wos_states_0[idx_2].hit_phi0_0 = st_2.hit_phi0_0;
    g_wos_states_0[idx_2].walker_active_0 = st_2.walker_active_0;
    g_wos_states_0[idx_2].walk_accum_0 = st_2.walk_accum_0;
    g_wos_states_0[idx_2].walk_val_rng_0 = st_2.walk_val_rng_0;
    return;
}

@compute
@workgroup_size(8, 8, 1)
fn wos_walk_commit(@builtin(global_invocation_id) tid_3 : vec3<u32>)
{
    var _S54 : u32 = tid_3.x;
    var _S55 : bool;
    if((_S54 >= (g_wparams_0.width_0)))
    {
        _S55 = true;
    }
    else
    {
        _S55 = ((tid_3.y) >= (g_wparams_0.height_0));
    }
    if(_S55)
    {
        return;
    }
    var idx_3 : u32 = tid_3.y * g_wparams_0.width_0 + _S54;
    var st_3 : WosPixelState_0;
    st_3.hit_phi0_0 = g_wos_states_0[idx_3].hit_phi0_0;
    st_3.walker_active_0 = g_wos_states_0[idx_3].walker_active_0;
    st_3.walk_accum_0 = g_wos_states_0[idx_3].walk_accum_0;
    st_3.walk_val_rng_0 = g_wos_states_0[idx_3].walk_val_rng_0;
    if(((st_3.hit_phi0_0.w) < -500.0f))
    {
        return;
    }
    st_3.walk_accum_0[i32(0)] = st_3.walk_accum_0[i32(0)] + st_3.walk_val_rng_0.x;
    st_3.walk_accum_0[i32(3)] = st_3.walk_accum_0[i32(3)] + 1.0f;
    g_wos_states_0[idx_3].hit_phi0_0 = st_3.hit_phi0_0;
    g_wos_states_0[idx_3].walker_active_0 = st_3.walker_active_0;
    g_wos_states_0[idx_3].walk_accum_0 = st_3.walk_accum_0;
    g_wos_states_0[idx_3].walk_val_rng_0 = st_3.walk_val_rng_0;
    return;
}

fn magma_colormap_0( t_in_0 : f32) -> vec3<f32>
{
    var t_2 : f32 = clamp(t_in_0, 0.0f, 1.0f);
    const c0_0 : vec3<f32> = vec3<f32>(0.014999999664723873f, 0.017999999225139618f, 0.045000001788139343f);
    const c1_0 : vec3<f32> = vec3<f32>(0.23999999463558197f, 0.05000000074505806f, 0.41999998688697815f);
    const c2_0 : vec3<f32> = vec3<f32>(0.68000000715255737f, 0.15999999642372131f, 0.46000000834465027f);
    const c3_0 : vec3<f32> = vec3<f32>(0.94999998807907104f, 0.46000000834465027f, 0.23999999463558197f);
    const c4_0 : vec3<f32> = vec3<f32>(0.99000000953674316f, 0.95999997854232788f, 0.72000002861022949f);
    if((t_2 < 0.25f))
    {
        return mix(c0_0, c1_0, vec3<f32>((t_2 * 4.0f)));
    }
    if((t_2 < 0.5f))
    {
        return mix(c1_0, c2_0, vec3<f32>(((t_2 - 0.25f) * 4.0f)));
    }
    if((t_2 < 0.75f))
    {
        return mix(c2_0, c3_0, vec3<f32>(((t_2 - 0.5f) * 4.0f)));
    }
    return mix(c3_0, c4_0, vec3<f32>(((t_2 - 0.75f) * 4.0f)));
}

@compute
@workgroup_size(8, 8, 1)
// shade pass
fn wos_shade(@builtin(global_invocation_id) tid_4 : vec3<u32>)
{
    var _S56 : u32 = tid_4.x;
    var _S57 : bool;
    if((_S56 >= (g_wparams_0.width_0)))
    {
        _S57 = true;
    }
    else
    {
        _S57 = ((tid_4.y) >= (g_wparams_0.height_0));
    }
    if(_S57)
    {
        return;
    }
    var st_4 : WosPixelState_std430_0 = g_wos_states_0[tid_4.y * g_wparams_0.width_0 + _S56];
    const bg_col_0 : vec3<f32> = vec3<f32>(0.0038000000640749931f, 0.0052000000141561031f, 0.008500000461935997f);
    var _S58 : f32 = g_wos_states_0[tid_4.y * g_wparams_0.width_0 + _S56].hit_phi0_0.w;
    var fresh_rgb_0 : vec3<f32>;
    if((_S58 >= -500.0f))
    {
        var u_scalar_0 : f32 = st_4.walk_accum_0.x / max(st_4.walk_accum_0.w, 1.0f);
        var dist_fade_0 : f32 = smoothstep(1.75f, 0.94999998807907104f, length(st_4.hit_phi0_0.xyz));
        var _S59 : f32;
        if((_S58 < 0.0f))
        {
            _S59 = 1.1200000047683716f;
        }
        else
        {
            _S59 = 0.94999998807907104f;
        }
        fresh_rgb_0 = mix(bg_col_0, magma_colormap_0(u_scalar_0 * _S59) + vec3<f32>(0.94999998807907104f, 0.85000002384185791f, 0.72000002861022949f) * vec3<f32>((smoothstep(0.054999999701976776f, 0.012000000104308128f, abs(fract(_S58 * 18.0f + 0.5f) - 0.5f)) * 0.2199999988079071f)) + vec3<f32>(1.0f, 0.95999997854232788f, 0.86000001430511475f) * vec3<f32>((smoothstep(0.012000000104308128f, 0.001500000013038516f, abs(_S58)) * 0.75f)), vec3<f32>(dist_fade_0));
    }
    else
    {
        fresh_rgb_0 = bg_col_0;
    }
    var final_rgb_0 : vec3<f32>;
    if(((g_wparams_0.accum_count_0) > u32(1)))
    {
        var _S60 : vec3<i32> = vec3<i32>(vec2<i32>(tid_4.xy), i32(0));
        final_rgb_0 = mix((textureLoad((g_accum_prev_0), ((_S60)).xy, ((_S60)).z)).xyz, fresh_rgb_0, vec3<f32>((1.0f / f32(g_wparams_0.accum_count_0))));
    }
    else
    {
        final_rgb_0 = fresh_rgb_0;
    }
    textureStore((g_accum_curr_0), (tid_4.xy), (vec4<f32>(final_rgb_0, 1.0f)));
    return;
}

