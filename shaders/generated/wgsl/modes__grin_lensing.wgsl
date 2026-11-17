struct GrinParams_std140_0
{
    @align(16) cam_pos_0 : vec4<f32>,
    @align(16) cam_fwd_0 : vec4<f32>,
    @align(16) cam_right_0 : vec4<f32>,
    @align(16) cam_up_0 : vec4<f32>,
    @align(16) bbox_min_tau_0 : vec4<f32>,
    @align(16) bbox_max_pad_0 : vec4<f32>,
    @align(16) width_0 : u32,
    @align(4) height_0 : u32,
    @align(8) num_nodes_0 : u32,
    @align(4) k_neighbors_0 : u32,
    @align(16) lambda_scale_0 : f32,
    @align(4) alpha_0 : f32,
    @align(8) beta_0 : f32,
    @align(4) dispersion_0 : f32,
    @align(16) step_size_0 : f32,
    @align(4) max_steps_0 : u32,
    @align(8) channel_scale_0 : f32,
    @align(4) channel_id_0 : u32,
};

@binding(0) @group(0) var<uniform> g_params_0 : GrinParams_std140_0;
struct GrinRayState_std430_0
{
    @align(16) pos_rem_0 : vec4<f32>,
    @align(16) mom_caustic_0 : vec4<f32>,
    @align(16) tint_minphi_0 : vec4<f32>,
    @align(16) exit_flags_0 : vec4<f32>,
};

@binding(6) @group(0) var<storage, read_write> g_states_0 : array<GrinRayState_std430_0>;

@binding(7) @group(0) var<storage, read_write> g_rgb_accum_0 : array<vec4<f32>>;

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

@binding(5) @group(0) var<storage, read_write> g_counters_0 : array<atomic<u32>>;

@binding(4) @group(0) var g_out_hdr_0 : texture_storage_2d<rgba32float, write>;

fn intersect_aabb_0( ro_0 : vec3<f32>,  rd_0 : vec3<f32>,  bmin_0 : vec3<f32>,  bmax_0 : vec3<f32>,  t_near_0 : ptr<function, f32>,  t_far_0 : ptr<function, f32>) -> bool
{
    var inv_d_0 : vec3<f32> = vec3<f32>(1.0f) / (vec3<f32>((vec3<i32>(sign((rd_0))))) * max(abs(rd_0), vec3<f32>(9.99999997475242708e-07f, 9.99999997475242708e-07f, 9.99999997475242708e-07f)));
    var t0_0 : vec3<f32> = (bmin_0 - ro_0) * inv_d_0;
    var t1_0 : vec3<f32> = (bmax_0 - ro_0) * inv_d_0;
    var _S1 : vec3<f32> = min(t0_0, t1_0);
    var _S2 : vec3<f32> = max(t0_0, t1_0);
    (*t_near_0) = max(max(_S1.x, _S1.y), _S1.z);
    var _S3 : f32 = min(min(_S2.x, _S2.y), _S2.z);
    (*t_far_0) = _S3;
    return (_S3 > (max((*t_near_0), 0.0f)));
}

fn sample_hdri_0( dir_0 : vec3<f32>) -> vec3<f32>
{
    var d_0 : vec3<f32> = normalize(dir_0);
    var y_0 : f32 = d_0.y;
    var phi_0 : f32 = atan2(d_0.z, d_0.x);
    const zenith_0 : vec3<f32> = vec3<f32>(0.0030000000260770321f, 0.0060000000521540642f, 0.014000000432133675f);
    const horizon_0 : vec3<f32> = vec3<f32>(0.017999999225139618f, 0.029999999329447746f, 0.061999998986721039f);
    const nadir_0 : vec3<f32> = vec3<f32>(0.0020000000949949026f, 0.0030000000260770321f, 0.0060000000521540642f);
    var sky_0 : vec3<f32>;
    if((y_0 >= 0.0f))
    {
        sky_0 = mix(horizon_0, zenith_0, vec3<f32>(pow(clamp(y_0, 0.0f, 1.0f), 0.55000001192092896f)));
    }
    else
    {
        sky_0 = mix(horizon_0 * vec3<f32>(0.60000002384185791f), nadir_0, vec3<f32>(pow(clamp(- y_0, 0.0f, 1.0f), 0.55000001192092896f)));
    }
    return sky_0 + vec3<f32>(1.0f, 0.77999997138977051f, 0.47999998927116394f) * vec3<f32>((pow(max(dot(d_0, normalize(vec3<f32>(0.55000001192092896f, 0.44999998807907104f, -0.68000000715255737f))), 0.0f), 36.0f) * 3.2000000476837158f)) + vec3<f32>(0.11999999731779099f, 0.77999997138977051f, 1.0f) * vec3<f32>((pow(max(dot(d_0, normalize(vec3<f32>(-0.69999998807907104f, 0.25f, -0.64999997615814209f))), 0.0f), 22.0f) * 2.4000000953674316f)) + vec3<f32>(0.85000002384185791f, 0.87999999523162842f, 0.98000001907348633f) * vec3<f32>((exp(- abs(y_0) * 24.0f) * 0.55000001192092896f)) + vec3<f32>(0.23999999463558197f, 0.56000000238418579f, 0.95999997854232788f) * vec3<f32>((max(smoothstep(0.041999999433755875f, 0.0099999997764825821f, abs(fract(phi_0 / 0.2617993950843811f + 0.5f) - 0.5f)), smoothstep(0.041999999433755875f, 0.0099999997764825821f, abs(fract((asin(clamp(y_0, -1.0f, 1.0f)) + 1.5707962512969971f) / 0.2617993950843811f + 0.5f) - 0.5f))) * 0.41999998688697815f));
}

fn point_aabb_dist_sq_0( p_0 : vec3<f32>,  bmin_1 : vec3<f32>,  bmax_1 : vec3<f32>) -> f32
{
    var d_1 : vec3<f32> = p_0 - clamp(p_0, bmin_1, bmax_1);
    return dot(d_1, d_1);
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

struct GrinRayState_0
{
     pos_rem_0 : vec4<f32>,
     mom_caustic_0 : vec4<f32>,
     tint_minphi_0 : vec4<f32>,
     exit_flags_0 : vec4<f32>,
};

struct SDFSample_0
{
     phi_1 : f32,
     grad_0 : vec3<f32>,
     color_0 : vec3<f32>,
     curvature_0 : f32,
};

fn eval_pat_sdf_0( _S4 : vec3<f32>,  _S5 : u32,  _S6 : f32,  _S7 : u32) -> SDFSample_0
{
    var kth_dist_sq_0 : f32;
    var kth_dist_sq_1 : f32;
    var max_slot_0 : u32;
    var result_0 : SDFSample_0;
    result_0.phi_1 = 0.0f;
    result_0.grad_0 = vec3<f32>(0.0f, 1.0f, 0.0f);
    result_0.color_0 = vec3<f32>(0.5f, 0.5f, 0.5f);
    result_0.curvature_0 = 0.0f;
    if(_S5 == u32(0))
    {
        return result_0;
    }
    var _S8 : u32 = min(max(_S7, u32(1)), u32(24));
    var best_idx_0 : array<u32, i32(24)>;
    var best_dist_sq_0 : array<f32, i32(24)>;
    var root_node_0 : BVHNode_std430_0 = g_bvh_nodes_0[u32(0)];
    var stack_0 : array<u32, i32(48)>;
    stack_0[i32(0)] = u32(0);
    var stack_d2_0 : array<f32, i32(48)>;
    stack_d2_0[i32(0)] = point_aabb_dist_sq_0(_S4, root_node_0.aabb_min_0, root_node_0.aabb_max_0);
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
        var _S9 : bool = (count_0 < _S8);
        var _S10 : bool;
        if(_S9)
        {
            _S10 = true;
        }
        else
        {
            _S10 = (node_d2_0 < kth_dist_sq_2);
        }
        var count_1 : u32;
        var max_slot_2 : u32;
        var sp_2 : i32;
        if(_S10)
        {
            var node_0 : BVHNode_std430_0 = g_bvh_nodes_0[node_idx_0];
            var _S11 : bool;
            if((((node_0.right_or_count_0) & (u32(2147483648)))) != u32(0))
            {
                var _S12 : u32 = ((node_0.right_or_count_0) & (u32(2147483647)));
                max_slot_0 = max_slot_1;
                kth_dist_sq_0 = kth_dist_sq_2;
                var i_0 : u32 = u32(0);
                count_1 = count_0;
                loop
                {
                    if((i_0 < _S12))
                    {
                    }
                    else
                    {
                        break;
                    }
                    var pid_0 : u32 = node_0.left_or_start_0 + i_0;
                    var diff_0 : vec3<f32> = _S4 - g_points_h_0[pid_0].xyz;
                    var d2_0 : f32 = dot(diff_0, diff_0);
                    if((count_1 < _S8))
                    {
                        best_idx_0[count_1] = pid_0;
                        best_dist_sq_0[count_1] = d2_0;
                        if(count_1 == u32(0))
                        {
                            _S11 = true;
                        }
                        else
                        {
                            _S11 = (d2_0 > (best_dist_sq_0[max_slot_0]));
                        }
                        if(_S11)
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
                                if((j_0 < _S8))
                                {
                                }
                                else
                                {
                                    break;
                                }
                                var _S13 : u32 = j_0;
                                if(((best_dist_sq_0[_S13]) > kth_dist_sq_1))
                                {
                                    kth_dist_sq_1 = best_dist_sq_0[_S13];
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
                var d2_l_0 : f32 = point_aabb_dist_sq_0(_S4, ln_0.aabb_min_0, ln_0.aabb_max_0);
                var d2_r_0 : f32 = point_aabb_dist_sq_0(_S4, rn_0.aabb_min_0, rn_0.aabb_max_0);
                var sp_3 : i32;
                var _S14 : bool;
                var _S15 : bool;
                var _S16 : bool;
                if((d2_l_0 < d2_r_0))
                {
                    if(_S9)
                    {
                        _S11 = true;
                    }
                    else
                    {
                        _S11 = (d2_r_0 < kth_dist_sq_2);
                    }
                    if(_S11)
                    {
                        _S14 = (sp_1 < i32(48));
                    }
                    else
                    {
                        _S14 = false;
                    }
                    if(_S14)
                    {
                        stack_0[sp_1] = node_0.right_or_count_0;
                        stack_d2_0[sp_1] = d2_r_0;
                        sp_2 = sp_1 + i32(1);
                    }
                    else
                    {
                        sp_2 = sp_1;
                    }
                    if(_S9)
                    {
                        _S15 = true;
                    }
                    else
                    {
                        _S15 = (d2_l_0 < kth_dist_sq_2);
                    }
                    if(_S15)
                    {
                        _S16 = (sp_2 < i32(48));
                    }
                    else
                    {
                        _S16 = false;
                    }
                    if(_S16)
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
                    if(_S9)
                    {
                        _S11 = true;
                    }
                    else
                    {
                        _S11 = (d2_l_0 < kth_dist_sq_2);
                    }
                    if(_S11)
                    {
                        _S14 = (sp_1 < i32(48));
                    }
                    else
                    {
                        _S14 = false;
                    }
                    if(_S14)
                    {
                        stack_0[sp_1] = node_0.left_or_start_0;
                        stack_d2_0[sp_1] = d2_l_0;
                        sp_2 = sp_1 + i32(1);
                    }
                    else
                    {
                        sp_2 = sp_1;
                    }
                    if(_S9)
                    {
                        _S15 = true;
                    }
                    else
                    {
                        _S15 = (d2_r_0 < kth_dist_sq_2);
                    }
                    if(_S15)
                    {
                        _S16 = (sp_2 < i32(48));
                    }
                    else
                    {
                        _S16 = false;
                    }
                    if(_S16)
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
        var _S17 : f32 = min(kth_dist_sq_0, best_dist_sq_0[max_slot_0]);
        var _S18 : f32 = max(kth_dist_sq_1, best_dist_sq_0[max_slot_0]);
        var i_2 : u32 = max_slot_0 + u32(1);
        kth_dist_sq_0 = _S17;
        kth_dist_sq_1 = _S18;
        max_slot_0 = i_2;
    }
    var _S19 : f32 = sqrt(max(kth_dist_sq_0, 0.0f));
    var lam_0 : f32 = _S6 * (64.0f / max(0.5f * sqrt(max(kth_dist_sq_1, 0.0f)), 9.9999997473787516e-06f));
    const _S20 : vec3<f32> = vec3<f32>(0.0f, 0.0f, 0.0f);
    max_slot_0 = u32(0);
    var g_sum_0 : f32 = 0.0f;
    var grad_term_sum_0 : vec3<f32> = _S20;
    var r_hat_sum_0 : vec3<f32> = _S20;
    var color_sum_0 : vec3<f32> = _S20;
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
        var diff_1 : vec3<f32> = _S4 - g_points_h_0[best_idx_0[max_slot_0]].xyz;
        var d_2 : f32 = sqrt(max(best_dist_sq_0[max_slot_0], 0.0f));
        var w_0 : f32 = exp(- lam_0 * max(d_2 - _S19, 0.0f));
        var r_hat_0 : vec3<f32>;
        if((d_2 > 1.00000001168609742e-07f))
        {
            r_hat_0 = diff_1 / vec3<f32>(d_2);
        }
        else
        {
            r_hat_0 = _S20;
        }
        var _S21 : TorusPrimitive_std430_0 = g_tori_0[pid_1];
        var gz_1 : f32;
        var grad_g_1 : vec3<f32>;
        torus_sdf_and_grad_0(_S4, &(_S21), &(gz_1), &(grad_g_1));
        var g_sum_1 : f32 = g_sum_0 + w_0 * gz_1;
        var _S22 : vec3<f32> = vec3<f32>(w_0);
        var grad_term_sum_1 : vec3<f32> = grad_term_sum_0 + _S22 * (grad_g_1 - vec3<f32>(lam_0) * r_hat_0 * vec3<f32>(gz_1));
        var r_hat_sum_1 : vec3<f32> = r_hat_sum_0 + _S22 * r_hat_0;
        var color_sum_1 : vec3<f32> = color_sum_0 + _S22 * _S21.meta_0.yzw;
        var curv_sum_1 : f32 = curv_sum_0 + w_0 * _S21.meta_0.x;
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
    var _S23 : vec3<f32> = vec3<f32>(inv_w_0);
    var A_0 : vec3<f32> = grad_term_sum_0 * _S23;
    var B_0 : vec3<f32> = vec3<f32>(lam_0) * r_hat_sum_0 * _S23;
    result_0.phi_1 = dist_0;
    result_0.grad_0 = A_0 + vec3<f32>(dist_0) * B_0;
    result_0.color_0 = color_sum_0 * _S23;
    result_0.curvature_0 = curv_sum_0 * inv_w_0;
    return result_0;
}

@compute
@workgroup_size(8, 8, 1)
fn grin_init(@builtin(global_invocation_id) tid_0 : vec3<u32>)
{
    var _S24 : u32 = tid_0.x;
    var _S25 : bool;
    if((_S24 >= (g_params_0.width_0)))
    {
        _S25 = true;
    }
    else
    {
        _S25 = ((tid_0.y) >= (g_params_0.height_0));
    }
    if(_S25)
    {
        return;
    }
    var idx_0 : u32 = tid_0.y * g_params_0.width_0 + _S24;
    var _S26 : vec2<f32> = (vec2<f32>(tid_0.xy) + vec2<f32>(0.5f)) / vec2<f32>(f32(g_params_0.width_0), f32(g_params_0.height_0)) * vec2<f32>(2.0f) - vec2<f32>(1.0f);
    var ndc_0 : vec2<f32> = _S26;
    ndc_0[i32(1)] = - _S26.y;
    var ro_1 : vec3<f32> = g_params_0.cam_pos_0.xyz;
    var rd_1 : vec3<f32> = normalize(g_params_0.cam_fwd_0.xyz + vec3<f32>(ndc_0.x) * g_params_0.cam_right_0.xyz + vec3<f32>(ndc_0.y) * g_params_0.cam_up_0.xyz);
    const _S27 : vec3<f32> = vec3<f32>(0.2800000011920929f, 0.2800000011920929f, 0.2800000011920929f);
    var st_0 : GrinRayState_0;
    var t_near_1 : f32;
    var t_far_1 : f32;
    var _S28 : bool = intersect_aabb_0(ro_1, rd_1, g_params_0.bbox_min_tau_0.xyz - _S27, g_params_0.bbox_max_pad_0.xyz + _S27, &(t_near_1), &(t_far_1));
    if(!_S28)
    {
        st_0.pos_rem_0 = vec4<f32>(ro_1, -1.0f);
        st_0.mom_caustic_0 = vec4<f32>(rd_1, 0.0f);
        st_0.tint_minphi_0 = vec4<f32>(1.0f, 1.0f, 1.0f, 1.0e+06f);
        st_0.exit_flags_0 = vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f);
        g_states_0[idx_0].pos_rem_0 = st_0.pos_rem_0;
        g_states_0[idx_0].mom_caustic_0 = st_0.mom_caustic_0;
        g_states_0[idx_0].tint_minphi_0 = st_0.tint_minphi_0;
        g_states_0[idx_0].exit_flags_0 = st_0.exit_flags_0;
        g_rgb_accum_0[idx_0] = vec4<f32>(sample_hdri_0(rd_1), 0.0f);
        return;
    }
    var _S29 : f32 = max(t_near_1, 0.0f);
    var _S30 : f32 = max(t_far_1 - _S29, 0.20000000298023224f);
    var entry_x_0 : vec3<f32> = ro_1 + rd_1 * vec3<f32>(_S29);
    if((g_params_0.channel_id_0) == u32(0))
    {
        var _S31 : SDFSample_0 = eval_pat_sdf_0(entry_x_0, g_params_0.num_nodes_0, g_params_0.lambda_scale_0, g_params_0.k_neighbors_0);
        var _S32 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
        var _S33 : f32 = abs(_S31.phi_1);
        var n0_0 : f32 = 1.0f + g_params_0.alpha_0 * g_params_0.channel_scale_0 * exp(- g_params_0.beta_0 * _S33);
        st_0.pos_rem_0 = vec4<f32>(entry_x_0, _S30);
        st_0.mom_caustic_0 = vec4<f32>(rd_1 * vec3<f32>(n0_0), 0.0f);
        st_0.tint_minphi_0 = vec4<f32>(_S31.color_0, _S33);
        st_0.exit_flags_0 = vec4<f32>(0.0f, 0.0f, 0.0f, 1.0f);
        g_states_0[idx_0].pos_rem_0 = st_0.pos_rem_0;
        g_states_0[idx_0].mom_caustic_0 = st_0.mom_caustic_0;
        g_states_0[idx_0].tint_minphi_0 = st_0.tint_minphi_0;
        g_states_0[idx_0].exit_flags_0 = st_0.exit_flags_0;
        g_rgb_accum_0[idx_0] = vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f);
    }
    else
    {
        var prev_0 : GrinRayState_std430_0 = g_states_0[idx_0];
        if(((g_states_0[idx_0].tint_minphi_0.w) >= (g_params_0.bbox_min_tau_0.w)))
        {
            st_0.pos_rem_0 = prev_0.pos_rem_0;
            st_0.mom_caustic_0 = prev_0.mom_caustic_0;
            st_0.tint_minphi_0 = prev_0.tint_minphi_0;
            st_0.exit_flags_0 = prev_0.exit_flags_0;
            st_0.pos_rem_0[i32(3)] = -1.0f;
            g_states_0[idx_0].pos_rem_0 = st_0.pos_rem_0;
            g_states_0[idx_0].mom_caustic_0 = st_0.mom_caustic_0;
            g_states_0[idx_0].tint_minphi_0 = st_0.tint_minphi_0;
            g_states_0[idx_0].exit_flags_0 = st_0.exit_flags_0;
            return;
        }
        st_0.pos_rem_0 = vec4<f32>(entry_x_0, _S30);
        st_0.mom_caustic_0 = vec4<f32>(rd_1, 0.0f);
        st_0.tint_minphi_0 = prev_0.tint_minphi_0;
        st_0.exit_flags_0 = vec4<f32>(0.0f, 0.0f, 0.0f, 1.0f);
        g_states_0[idx_0].pos_rem_0 = st_0.pos_rem_0;
        g_states_0[idx_0].mom_caustic_0 = st_0.mom_caustic_0;
        g_states_0[idx_0].tint_minphi_0 = st_0.tint_minphi_0;
        g_states_0[idx_0].exit_flags_0 = st_0.exit_flags_0;
    }
    return;
}

fn eval_pat_1nn_dist_0( _S34 : vec3<f32>,  _S35 : u32) -> f32
{
    if(_S35 == u32(0))
    {
        return 1.0f;
    }
    var root_0 : BVHNode_std430_0 = g_bvh_nodes_0[u32(0)];
    var stack_1 : array<u32, i32(48)>;
    stack_1[i32(0)] = u32(0);
    var stack_d2_1 : array<f32, i32(48)>;
    stack_d2_1[i32(0)] = point_aabb_dist_sq_0(_S34, root_0.aabb_min_0, root_0.aabb_max_0);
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
                var _S36 : u32 = ((node_1.right_or_count_0) & (u32(2147483647)));
                best_d2_1 = best_d2_0;
                var i_3 : u32 = u32(0);
                loop
                {
                    if((i_3 < _S36))
                    {
                    }
                    else
                    {
                        break;
                    }
                    var diff_2 : vec3<f32> = _S34 - g_points_h_0[node_1.left_or_start_0 + i_3].xyz;
                    var _S37 : f32 = min(best_d2_1, dot(diff_2, diff_2));
                    var i_4 : u32 = i_3 + u32(1);
                    best_d2_1 = _S37;
                    i_3 = i_4;
                }
                sp_6 = sp_5;
            }
            else
            {
                var ln_1 : BVHNode_std430_0 = g_bvh_nodes_0[node_1.left_or_start_0];
                var rn_1 : BVHNode_std430_0 = g_bvh_nodes_0[node_1.right_or_count_0];
                var d2_l_1 : f32 = point_aabb_dist_sq_0(_S34, ln_1.aabb_min_0, ln_1.aabb_max_0);
                var d2_r_1 : f32 = point_aabb_dist_sq_0(_S34, rn_1.aabb_min_0, rn_1.aabb_max_0);
                var sp_7 : i32;
                var _S38 : bool;
                var _S39 : bool;
                if((d2_l_1 < d2_r_1))
                {
                    if((d2_r_1 < best_d2_0))
                    {
                        _S38 = (sp_5 < i32(48));
                    }
                    else
                    {
                        _S38 = false;
                    }
                    if(_S38)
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
                        _S39 = (sp_6 < i32(48));
                    }
                    else
                    {
                        _S39 = false;
                    }
                    if(_S39)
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
                        _S38 = (sp_5 < i32(48));
                    }
                    else
                    {
                        _S38 = false;
                    }
                    if(_S38)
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
                        _S39 = (sp_6 < i32(48));
                    }
                    else
                    {
                        _S39 = false;
                    }
                    if(_S39)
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
fn grin_step(@builtin(global_invocation_id) tid_1 : vec3<u32>)
{
    var _S40 : u32 = tid_1.x;
    var _S41 : bool;
    if((_S40 >= (g_params_0.width_0)))
    {
        _S41 = true;
    }
    else
    {
        _S41 = ((tid_1.y) >= (g_params_0.height_0));
    }
    if(_S41)
    {
        return;
    }
    var idx_1 : u32 = tid_1.y * g_params_0.width_0 + _S40;
    var st_1 : GrinRayState_0;
    st_1.pos_rem_0 = g_states_0[idx_1].pos_rem_0;
    st_1.mom_caustic_0 = g_states_0[idx_1].mom_caustic_0;
    st_1.tint_minphi_0 = g_states_0[idx_1].tint_minphi_0;
    st_1.exit_flags_0 = g_states_0[idx_1].exit_flags_0;
    if(((st_1.pos_rem_0.w) <= 0.0f))
    {
        return;
    }
    var x_0 : vec3<f32> = st_1.pos_rem_0.xyz;
    var p_1 : vec3<f32> = st_1.mom_caustic_0.xyz;
    var _S42 : f32 = eval_pat_1nn_dist_0(x_0, g_params_0.num_nodes_0);
    if((_S42 > (g_params_0.bbox_min_tau_0.w * 1.3999999761581421f)))
    {
        var _S43 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
        var ds_far_0 : f32 = clamp(_S42 * 0.55000001192092896f, g_params_0.step_size_0, 0.2199999988079071f);
        st_1.pos_rem_0 = vec4<f32>(x_0 + vec3<f32>(ds_far_0) * normalize(p_1), st_1.pos_rem_0.w - ds_far_0);
        g_states_0[idx_1].pos_rem_0 = st_1.pos_rem_0;
        g_states_0[idx_1].mom_caustic_0 = st_1.mom_caustic_0;
        g_states_0[idx_1].tint_minphi_0 = st_1.tint_minphi_0;
        g_states_0[idx_1].exit_flags_0 = st_1.exit_flags_0;
        return;
    }
    var _S44 : SDFSample_0 = eval_pat_sdf_0(x_0, g_params_0.num_nodes_0, g_params_0.lambda_scale_0, g_params_0.k_neighbors_0);
    var _S45 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
    var abs_phi_0 : f32 = abs(_S44.phi_1);
    if((abs_phi_0 < (st_1.tint_minphi_0.w)))
    {
        st_1.tint_minphi_0 = vec4<f32>(_S44.color_0, abs_phi_0);
    }
    var alpha_c_0 : f32 = g_params_0.alpha_0 * g_params_0.channel_scale_0;
    var beta_1 : f32 = g_params_0.beta_0;
    var e_0 : f32 = exp(- g_params_0.beta_0 * abs_phi_0);
    var n_0 : f32 = 1.0f + alpha_c_0 * e_0;
    var sgn_phi_0 : f32;
    if(((_S44.phi_1) >= 0.0f))
    {
        sgn_phi_0 = 1.0f;
    }
    else
    {
        sgn_phi_0 = -1.0f;
    }
    var grad_n_0 : vec3<f32> = vec3<f32>((- alpha_c_0 * beta_1 * e_0 * sgn_phi_0)) * _S44.grad_0;
    var ds_0 : f32 = clamp(max(abs_phi_0 * 0.44999998807907104f, g_params_0.step_size_0), g_params_0.step_size_0, 0.15999999642372131f);
    var _S46 : vec3<f32> = vec3<f32>(ds_0);
    var p_next_0 : vec3<f32> = p_1 + _S46 * grad_n_0;
    st_1.pos_rem_0 = vec4<f32>(x_0 + _S46 * ((p_1 + vec3<f32>((0.5f * ds_0)) * grad_n_0) / vec3<f32>(n_0)), st_1.pos_rem_0.w - ds_0);
    st_1.mom_caustic_0 = vec4<f32>(p_next_0, st_1.mom_caustic_0.w + length(p_next_0 - p_1));
    g_states_0[idx_1].pos_rem_0 = st_1.pos_rem_0;
    g_states_0[idx_1].mom_caustic_0 = st_1.mom_caustic_0;
    g_states_0[idx_1].tint_minphi_0 = st_1.tint_minphi_0;
    g_states_0[idx_1].exit_flags_0 = st_1.exit_flags_0;
    return;
}

@compute
@workgroup_size(8, 8, 1)
fn grin_channel_store(@builtin(global_invocation_id) tid_2 : vec3<u32>)
{
    var _S47 : u32 = tid_2.x;
    var _S48 : bool;
    if((_S47 >= (g_params_0.width_0)))
    {
        _S48 = true;
    }
    else
    {
        _S48 = ((tid_2.y) >= (g_params_0.height_0));
    }
    if(_S48)
    {
        return;
    }
    var idx_2 : u32 = tid_2.y * g_params_0.width_0 + _S47;
    var st_2 : GrinRayState_std430_0 = g_states_0[idx_2];
    if(((g_states_0[idx_2].exit_flags_0.w) < 0.5f))
    {
        return;
    }
    var col_0 : vec3<f32> = sample_hdri_0(normalize(st_2.mom_caustic_0.xyz));
    var acc_0 : vec4<f32> = g_rgb_accum_0[idx_2];
    if((g_params_0.channel_id_0) == u32(0))
    {
        acc_0 = vec4<f32>(col_0, st_2.mom_caustic_0.w);
    }
    else
    {
        if((g_params_0.channel_id_0) == u32(1))
        {
            _S48 = ((st_2.tint_minphi_0.w) < (g_params_0.bbox_min_tau_0.w));
        }
        else
        {
            _S48 = false;
        }
        if(_S48)
        {
            acc_0[i32(0)] = col_0.x + st_2.mom_caustic_0.w * 0.2199999988079071f;
        }
        else
        {
            if((g_params_0.channel_id_0) == u32(2))
            {
                _S48 = ((st_2.tint_minphi_0.w) < (g_params_0.bbox_min_tau_0.w));
            }
            else
            {
                _S48 = false;
            }
            if(_S48)
            {
                acc_0[i32(2)] = col_0.z + st_2.mom_caustic_0.w * 0.2199999988079071f;
            }
        }
    }
    g_rgb_accum_0[idx_2] = acc_0;
    return;
}

@compute
@workgroup_size(8, 8, 1)
// shade pass
fn grin_shade(@builtin(global_invocation_id) tid_3 : vec3<u32>)
{
    var _S49 : u32 = tid_3.x;
    var _S50 : bool;
    if((_S49 >= (g_params_0.width_0)))
    {
        _S50 = true;
    }
    else
    {
        _S50 = ((tid_3.y) >= (g_params_0.height_0));
    }
    if(_S50)
    {
        return;
    }
    var idx_3 : u32 = tid_3.y * g_params_0.width_0 + _S49;
    var st_3 : GrinRayState_std430_0 = g_states_0[idx_3];
    var acc_1 : vec4<f32> = g_rgb_accum_0[idx_3];
    var hdr_col_0 : vec3<f32> = g_rgb_accum_0[idx_3].xyz;
    var hdr_col_1 : vec3<f32>;
    if(((g_states_0[idx_3].exit_flags_0.w) >= 0.5f))
    {
        var min_phi_0 : f32 = st_3.tint_minphi_0.w;
        var caustic_g_0 : f32 = acc_1.w;
        var rim_fresnel_0 : f32 = exp(- min_phi_0 * 28.0f) * (0.039999999105930328f + 0.30000001192092896f * caustic_g_0);
        if(((g_params_0.dispersion_0) > 0.5f))
        {
            _S50 = (min_phi_0 < (g_params_0.bbox_min_tau_0.w));
        }
        else
        {
            _S50 = false;
        }
        if(_S50)
        {
            hdr_col_1 = hdr_col_0 + (vec3<f32>(0.0f, caustic_g_0 * 0.15999999642372131f, 0.0f) + vec3<f32>(0.2800000011920929f, 0.72000002861022949f, 1.0f) * vec3<f32>(rim_fresnel_0));
        }
        else
        {
            hdr_col_1 = hdr_col_0 + vec3<f32>(0.25f, 0.62000000476837158f, 1.0f) * vec3<f32>((caustic_g_0 * 0.18000000715255737f + rim_fresnel_0));
        }
    }
    else
    {
        hdr_col_1 = hdr_col_0;
    }
    textureStore((g_out_hdr_0), (tid_3.xy), (vec4<f32>(hdr_col_1, 1.0f)));
    return;
}

