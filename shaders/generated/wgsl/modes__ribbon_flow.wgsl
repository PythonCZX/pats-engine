struct _MatrixStorage_float4x4_ColMajorstd140_0
{
    @align(16) data_0 : array<vec4<f32>, i32(4)>,
};

struct RibbonParams_std140_0
{
    @align(16) view_proj_0 : _MatrixStorage_float4x4_ColMajorstd140_0,
    @align(16) cam_pos_0 : vec4<f32>,
    @align(16) guide_vec_0 : vec4<f32>,
    @align(16) num_particles_0 : u32,
    @align(4) num_tori_0 : u32,
    @align(8) num_nodes_0 : u32,
    @align(4) k_neighbors_0 : u32,
    @align(16) lambda_scale_0 : f32,
    @align(4) dt_0 : f32,
    @align(8) time_0 : f32,
    @align(4) ribbon_width_0 : f32,
    @align(16) noise_freq_0 : f32,
    @align(4) max_age_0 : f32,
    @align(8) frame_index_0 : u32,
    @align(4) pad0_0 : u32,
};

@binding(0) @group(0) var<uniform> g_rparams_0 : RibbonParams_std140_0;
struct ParticleState_std430_0
{
    @align(16) pos_age_0 : vec4<f32>,
    @align(16) vel_speed_0 : vec4<f32>,
};

@binding(4) @group(0) var<storage, read_write> g_states_0 : array<ParticleState_std430_0>;

struct ParticleTrail_std430_0
{
    @align(16) pts_0 : array<vec4<f32>, i32(8)>,
};

@binding(5) @group(0) var<storage, read_write> g_trails_0 : array<ParticleTrail_std430_0>;

@binding(3) @group(0) var<storage, read> g_points_h_0 : array<vec4<f32>>;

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

@binding(6) @group(0) var<storage, read_write> g_counters_0 : array<atomic<u32>>;

@binding(0) @group(1) var<storage, read> g_render_states_0 : array<ParticleState_std430_0>;

@binding(1) @group(1) var<storage, read> g_render_trails_0 : array<ParticleTrail_std430_0>;

fn pcg_hash_0( v_0 : u32) -> u32
{
    var state_0 : u32 = v_0 * u32(747796405) + u32(2891336453);
    var word_0 : u32 = ((((state_0 >> ((((state_0 >> (u32(28)))) + u32(4))))) ^ (state_0))) * u32(277803737);
    return (((word_0 >> (u32(22)))) ^ (word_0));
}

fn rand01_0( rng_0 : ptr<function, u32>) -> f32
{
    var _S1 : u32 = pcg_hash_0((*rng_0));
    (*rng_0) = _S1;
    return f32(_S1) * 2.32830643653869629e-10f;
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
    var v_1 : f32 = length(r_perp_0);
    var u0_0 : f32 = v_1 - R_0;
    var u_len_0 : f32 = sqrt(u0_0 * u0_0 + proj_0 * proj_0);
    (*gz_0) = s_0 * (u_len_0 - r_abs_0);
    if((u_len_0 > 1.00000001168609742e-07f))
    {
        var inv_u_0 : f32 = 1.0f / u_len_0;
        if((v_1 > 1.00000001168609742e-07f))
        {
            v_dir_0 = r_perp_0 / vec3<f32>(v_1);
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

fn permute4_0( x_0 : vec4<f32>) -> vec4<f32>
{
    return (((((x_0 * vec4<f32>(34.0f) + vec4<f32>(1.0f)) * x_0)) % ((vec4<f32>(289.0f)))));
}

fn taylor_inv_sqrt_0( r_0 : vec4<f32>) -> vec4<f32>
{
    return vec4<f32>(1.7928428649902344f) - vec4<f32>(0.85373473167419434f) * r_0;
}

fn snoise3d_0( v_2 : vec3<f32>) -> f32
{
    const _S2 : vec3<f32> = vec3<f32>(0.3333333432674408f, 0.3333333432674408f, 0.3333333432674408f);
    var i_0 : vec3<f32> = floor(v_2 + vec3<f32>(dot(v_2, _S2)));
    const _S3 : vec3<f32> = vec3<f32>(0.1666666716337204f, 0.1666666716337204f, 0.1666666716337204f);
    var x0_0 : vec3<f32> = v_2 - i_0 + vec3<f32>(dot(i_0, _S3));
    var g_0 : vec3<f32> = step(x0_0.yzx, x0_0.xyz);
    var _S4 : vec3<f32> = g_0.xyz;
    var _S5 : vec3<f32> = (vec3<f32>(1.0f) - g_0).zxy;
    var _S6 : vec3<f32> = min(_S4, _S5);
    var _S7 : vec3<f32> = max(_S4, _S5);
    var x1_0 : vec3<f32> = x0_0 - _S6 + _S3;
    var x2_0 : vec3<f32> = x0_0 - _S7 + _S2;
    var x3_0 : vec3<f32> = x0_0 - vec3<f32>(0.5f, 0.5f, 0.5f);
    var i_1 : vec3<f32> = ((((i_0)) % ((vec3<f32>(289.0f)))));
    var p_1 : vec4<f32> = permute4_0(permute4_0(permute4_0(vec4<f32>(i_1.z) + vec4<f32>(0.0f, _S6.z, _S7.z, 1.0f)) + vec4<f32>(i_1.y) + vec4<f32>(0.0f, _S6.y, _S7.y, 1.0f)) + vec4<f32>(i_1.x) + vec4<f32>(0.0f, _S6.x, _S7.x, 1.0f));
    var ns_0 : vec3<f32> = vec3<f32>(0.1428571492433548f) * vec3<f32>(2.0f, 0.5f, 1.0f) - vec3<f32>(0.0f, 1.0f, 0.0f);
    var _S8 : vec4<f32> = vec4<f32>(ns_0.z);
    var j_0 : vec4<f32> = p_1 - vec4<f32>(49.0f) * floor(p_1 * _S8 * _S8);
    var x_1 : vec4<f32> = floor(j_0 * _S8);
    var _S9 : vec4<f32> = vec4<f32>(ns_0.x);
    var _S10 : vec4<f32> = ns_0.yyyy;
    var x_2 : vec4<f32> = x_1 * _S9 + _S10;
    var y_0 : vec4<f32> = floor(j_0 - vec4<f32>(7.0f) * x_1) * _S9 + _S10;
    var _S11 : vec4<f32> = vec4<f32>(1.0f);
    var h_0 : vec4<f32> = _S11 - abs(x_2) - abs(y_0);
    var b0_0 : vec4<f32> = vec4<f32>(x_2.xy, y_0.xy);
    var b1_0 : vec4<f32> = vec4<f32>(x_2.zw, y_0.zw);
    var _S12 : vec4<f32> = vec4<f32>(2.0f);
    var sh_0 : vec4<f32> = - step(h_0, vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f));
    var a0_0 : vec4<f32> = b0_0.xzyw + (floor(b0_0) * _S12 + _S11).xzyw * sh_0.xxyy;
    var a1_0 : vec4<f32> = b1_0.xzyw + (floor(b1_0) * _S12 + _S11).xzyw * sh_0.zzww;
    var p0_0 : vec3<f32> = vec3<f32>(a0_0.xy, h_0.x);
    var p1_0 : vec3<f32> = vec3<f32>(a0_0.zw, h_0.y);
    var p2_0 : vec3<f32> = vec3<f32>(a1_0.xy, h_0.z);
    var p3_0 : vec3<f32> = vec3<f32>(a1_0.zw, h_0.w);
    var norm_0 : vec4<f32> = taylor_inv_sqrt_0(vec4<f32>(dot(p0_0, p0_0), dot(p1_0, p1_0), dot(p2_0, p2_0), dot(p3_0, p3_0)));
    var _S13 : vec4<f32> = max(vec4<f32>(0.60000002384185791f) - vec4<f32>(dot(x0_0, x0_0), dot(x1_0, x1_0), dot(x2_0, x2_0), dot(x3_0, x3_0)), vec4<f32>(0.0f));
    var m_0 : vec4<f32> = _S13 * _S13;
    return 42.0f * dot(m_0 * m_0, vec4<f32>(dot(p0_0 * vec3<f32>(norm_0.x), x0_0), dot(p1_0 * vec3<f32>(norm_0.y), x1_0), dot(p2_0 * vec3<f32>(norm_0.z), x2_0), dot(p3_0 * vec3<f32>(norm_0.w), x3_0)));
}

fn potential_vec_0( p_2 : vec3<f32>) -> vec3<f32>
{
    return vec3<f32>(snoise3d_0(p_2 + vec3<f32>(0.0f, 13.699999809265137f, 29.299999237060547f)), snoise3d_0(p_2 + vec3<f32>(41.200000762939453f, 5.0999999046325684f, 17.899999618530273f)), snoise3d_0(p_2 + vec3<f32>(23.799999237060547f, 67.400001525878906f, 3.5999999046325684f)));
}

fn curl_noise_0( p_3 : vec3<f32>) -> vec3<f32>
{
    const _S14 : vec3<f32> = vec3<f32>(0.0099999997764825821f, 0.0f, 0.0f);
    var px1_0 : vec3<f32> = potential_vec_0(p_3 + _S14);
    var px0_0 : vec3<f32> = potential_vec_0(p_3 - _S14);
    const _S15 : vec3<f32> = vec3<f32>(0.0f, 0.0099999997764825821f, 0.0f);
    var py1_0 : vec3<f32> = potential_vec_0(p_3 + _S15);
    var py0_0 : vec3<f32> = potential_vec_0(p_3 - _S15);
    const _S16 : vec3<f32> = vec3<f32>(0.0f, 0.0f, 0.0099999997764825821f);
    var pz1_0 : vec3<f32> = potential_vec_0(p_3 + _S16);
    var pz0_0 : vec3<f32> = potential_vec_0(p_3 - _S16);
    return vec3<f32>((py1_0.z - py0_0.z) * 50.0f - (pz1_0.y - pz0_0.y) * 50.0f, (pz1_0.x - pz0_0.x) * 50.0f - (px1_0.z - px0_0.z) * 50.0f, (px1_0.y - px0_0.y) * 50.0f - (py1_0.x - py0_0.x) * 50.0f);
}

struct ParticleState_0
{
     pos_age_0 : vec4<f32>,
     vel_speed_0 : vec4<f32>,
};

struct ParticleTrail_0
{
     pts_0 : array<vec4<f32>, i32(8)>,
};

struct SDFSample_0
{
     phi_0 : f32,
     grad_0 : vec3<f32>,
     color_0 : vec3<f32>,
     curvature_0 : f32,
};

fn eval_pat_sdf_0( _S17 : vec3<f32>,  _S18 : u32,  _S19 : f32,  _S20 : u32) -> SDFSample_0
{
    var kth_dist_sq_0 : f32;
    var kth_dist_sq_1 : f32;
    var max_slot_0 : u32;
    var result_0 : SDFSample_0;
    result_0.phi_0 = 0.0f;
    result_0.grad_0 = vec3<f32>(0.0f, 1.0f, 0.0f);
    result_0.color_0 = vec3<f32>(0.5f, 0.5f, 0.5f);
    result_0.curvature_0 = 0.0f;
    if(_S18 == u32(0))
    {
        return result_0;
    }
    var _S21 : u32 = min(max(_S20, u32(1)), u32(24));
    var best_idx_0 : array<u32, i32(24)>;
    var best_dist_sq_0 : array<f32, i32(24)>;
    var root_node_0 : BVHNode_std430_0 = g_bvh_nodes_0[u32(0)];
    var stack_0 : array<u32, i32(48)>;
    stack_0[i32(0)] = u32(0);
    var stack_d2_0 : array<f32, i32(48)>;
    stack_d2_0[i32(0)] = point_aabb_dist_sq_0(_S17, root_node_0.aabb_min_0, root_node_0.aabb_max_0);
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
        var _S22 : bool = (count_0 < _S21);
        var _S23 : bool;
        if(_S22)
        {
            _S23 = true;
        }
        else
        {
            _S23 = (node_d2_0 < kth_dist_sq_2);
        }
        var count_1 : u32;
        var max_slot_2 : u32;
        var sp_2 : i32;
        if(_S23)
        {
            var node_0 : BVHNode_std430_0 = g_bvh_nodes_0[node_idx_0];
            var _S24 : bool;
            if((((node_0.right_or_count_0) & (u32(2147483648)))) != u32(0))
            {
                var _S25 : u32 = ((node_0.right_or_count_0) & (u32(2147483647)));
                max_slot_0 = max_slot_1;
                kth_dist_sq_0 = kth_dist_sq_2;
                var i_2 : u32 = u32(0);
                count_1 = count_0;
                loop
                {
                    if((i_2 < _S25))
                    {
                    }
                    else
                    {
                        break;
                    }
                    var pid_0 : u32 = node_0.left_or_start_0 + i_2;
                    var diff_0 : vec3<f32> = _S17 - g_points_h_0[pid_0].xyz;
                    var d2_0 : f32 = dot(diff_0, diff_0);
                    if((count_1 < _S21))
                    {
                        best_idx_0[count_1] = pid_0;
                        best_dist_sq_0[count_1] = d2_0;
                        if(count_1 == u32(0))
                        {
                            _S24 = true;
                        }
                        else
                        {
                            _S24 = (d2_0 > (best_dist_sq_0[max_slot_0]));
                        }
                        if(_S24)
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
                            var j_1 : u32 = u32(1);
                            loop
                            {
                                if((j_1 < _S21))
                                {
                                }
                                else
                                {
                                    break;
                                }
                                var _S26 : u32 = j_1;
                                if(((best_dist_sq_0[_S26]) > kth_dist_sq_1))
                                {
                                    kth_dist_sq_1 = best_dist_sq_0[_S26];
                                    max_slot_2 = j_1;
                                }
                                j_1 = j_1 + u32(1);
                            }
                        }
                        else
                        {
                            max_slot_2 = max_slot_0;
                            kth_dist_sq_1 = kth_dist_sq_0;
                        }
                    }
                    var i_3 : u32 = i_2 + u32(1);
                    max_slot_0 = max_slot_2;
                    kth_dist_sq_0 = kth_dist_sq_1;
                    i_2 = i_3;
                }
                kth_dist_sq_1 = kth_dist_sq_0;
                max_slot_2 = max_slot_0;
                sp_2 = sp_1;
            }
            else
            {
                var ln_0 : BVHNode_std430_0 = g_bvh_nodes_0[node_0.left_or_start_0];
                var rn_0 : BVHNode_std430_0 = g_bvh_nodes_0[node_0.right_or_count_0];
                var d2_l_0 : f32 = point_aabb_dist_sq_0(_S17, ln_0.aabb_min_0, ln_0.aabb_max_0);
                var d2_r_0 : f32 = point_aabb_dist_sq_0(_S17, rn_0.aabb_min_0, rn_0.aabb_max_0);
                var sp_3 : i32;
                var _S27 : bool;
                var _S28 : bool;
                var _S29 : bool;
                if((d2_l_0 < d2_r_0))
                {
                    if(_S22)
                    {
                        _S24 = true;
                    }
                    else
                    {
                        _S24 = (d2_r_0 < kth_dist_sq_2);
                    }
                    if(_S24)
                    {
                        _S27 = (sp_1 < i32(48));
                    }
                    else
                    {
                        _S27 = false;
                    }
                    if(_S27)
                    {
                        stack_0[sp_1] = node_0.right_or_count_0;
                        stack_d2_0[sp_1] = d2_r_0;
                        sp_2 = sp_1 + i32(1);
                    }
                    else
                    {
                        sp_2 = sp_1;
                    }
                    if(_S22)
                    {
                        _S28 = true;
                    }
                    else
                    {
                        _S28 = (d2_l_0 < kth_dist_sq_2);
                    }
                    if(_S28)
                    {
                        _S29 = (sp_2 < i32(48));
                    }
                    else
                    {
                        _S29 = false;
                    }
                    if(_S29)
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
                    if(_S22)
                    {
                        _S24 = true;
                    }
                    else
                    {
                        _S24 = (d2_l_0 < kth_dist_sq_2);
                    }
                    if(_S24)
                    {
                        _S27 = (sp_1 < i32(48));
                    }
                    else
                    {
                        _S27 = false;
                    }
                    if(_S27)
                    {
                        stack_0[sp_1] = node_0.left_or_start_0;
                        stack_d2_0[sp_1] = d2_l_0;
                        sp_2 = sp_1 + i32(1);
                    }
                    else
                    {
                        sp_2 = sp_1;
                    }
                    if(_S22)
                    {
                        _S28 = true;
                    }
                    else
                    {
                        _S28 = (d2_r_0 < kth_dist_sq_2);
                    }
                    if(_S28)
                    {
                        _S29 = (sp_2 < i32(48));
                    }
                    else
                    {
                        _S29 = false;
                    }
                    if(_S29)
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
        var _S30 : f32 = min(kth_dist_sq_0, best_dist_sq_0[max_slot_0]);
        var _S31 : f32 = max(kth_dist_sq_1, best_dist_sq_0[max_slot_0]);
        var i_4 : u32 = max_slot_0 + u32(1);
        kth_dist_sq_0 = _S30;
        kth_dist_sq_1 = _S31;
        max_slot_0 = i_4;
    }
    var _S32 : f32 = sqrt(max(kth_dist_sq_0, 0.0f));
    var lam_0 : f32 = _S19 * (64.0f / max(0.5f * sqrt(max(kth_dist_sq_1, 0.0f)), 9.9999997473787516e-06f));
    const _S33 : vec3<f32> = vec3<f32>(0.0f, 0.0f, 0.0f);
    max_slot_0 = u32(0);
    var g_sum_0 : f32 = 0.0f;
    var grad_term_sum_0 : vec3<f32> = _S33;
    var r_hat_sum_0 : vec3<f32> = _S33;
    var color_sum_0 : vec3<f32> = _S33;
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
        var diff_1 : vec3<f32> = _S17 - g_points_h_0[best_idx_0[max_slot_0]].xyz;
        var d_1 : f32 = sqrt(max(best_dist_sq_0[max_slot_0], 0.0f));
        var w_0 : f32 = exp(- lam_0 * max(d_1 - _S32, 0.0f));
        var r_hat_0 : vec3<f32>;
        if((d_1 > 1.00000001168609742e-07f))
        {
            r_hat_0 = diff_1 / vec3<f32>(d_1);
        }
        else
        {
            r_hat_0 = _S33;
        }
        var _S34 : TorusPrimitive_std430_0 = g_tori_0[pid_1];
        var gz_1 : f32;
        var grad_g_1 : vec3<f32>;
        torus_sdf_and_grad_0(_S17, &(_S34), &(gz_1), &(grad_g_1));
        var g_sum_1 : f32 = g_sum_0 + w_0 * gz_1;
        var _S35 : vec3<f32> = vec3<f32>(w_0);
        var grad_term_sum_1 : vec3<f32> = grad_term_sum_0 + _S35 * (grad_g_1 - vec3<f32>(lam_0) * r_hat_0 * vec3<f32>(gz_1));
        var r_hat_sum_1 : vec3<f32> = r_hat_sum_0 + _S35 * r_hat_0;
        var color_sum_1 : vec3<f32> = color_sum_0 + _S35 * _S34.meta_0.yzw;
        var curv_sum_1 : f32 = curv_sum_0 + w_0 * _S34.meta_0.x;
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
    var _S36 : vec3<f32> = vec3<f32>(inv_w_0);
    var A_0 : vec3<f32> = grad_term_sum_0 * _S36;
    var B_0 : vec3<f32> = vec3<f32>(lam_0) * r_hat_sum_0 * _S36;
    result_0.phi_0 = dist_0;
    result_0.grad_0 = A_0 + vec3<f32>(dist_0) * B_0;
    result_0.color_0 = color_sum_0 * _S36;
    result_0.curvature_0 = curv_sum_0 * inv_w_0;
    return result_0;
}

@compute
@workgroup_size(64, 1, 1)
fn advect_ribbons(@builtin(global_invocation_id) tid_0 : vec3<u32>)
{
    var pid_2 : u32 = tid_0.x;
    var need_reset_0 : bool;
    if((pid_2 >= (g_rparams_0.num_particles_0)))
    {
        need_reset_0 = true;
    }
    else
    {
        need_reset_0 = (g_rparams_0.num_tori_0) == u32(0);
    }
    if(need_reset_0)
    {
        return;
    }
    var st_0 : ParticleState_0;
    st_0.pos_age_0 = g_states_0[pid_2].pos_age_0;
    st_0.vel_speed_0 = g_states_0[pid_2].vel_speed_0;
    var tr_0 : ParticleTrail_0;
    tr_0.pts_0 = g_trails_0[pid_2].pts_0;
    if((g_rparams_0.frame_index_0) == u32(0))
    {
        need_reset_0 = true;
    }
    else
    {
        need_reset_0 = ((st_0.pos_age_0.w) >= (g_rparams_0.max_age_0));
    }
    if(need_reset_0)
    {
        need_reset_0 = true;
    }
    else
    {
        need_reset_0 = ((st_0.pos_age_0.w) < 0.0f);
    }
    var k_0 : i32;
    if(need_reset_0)
    {
        var _S37 : u32 = pcg_hash_0((pid_2 ^ ((g_rparams_0.frame_index_0 * u32(1664525) + u32(1013904223)))));
        var rng_1 : u32 = _S37;
        var seed_idx_0 : u32 = (_S37 + pid_2 * u32(2654435761)) % g_rparams_0.num_tori_0;
        var p0_1 : vec3<f32> = g_points_h_0[seed_idx_0].xyz;
        var _S38 : f32 = rand01_0(&(rng_1));
        var _S39 : f32 = _S38 - 0.5f;
        var _S40 : f32 = rand01_0(&(rng_1));
        var _S41 : f32 = _S40 - 0.5f;
        var _S42 : f32 = rand01_0(&(rng_1));
        var p_seed_0 : vec3<f32> = p0_1 + vec3<f32>(_S39, _S41, _S42 - 0.5f) * vec3<f32>(0.014999999664723873f);
        var _S43 : SDFSample_0 = eval_pat_sdf_0(p_seed_0, g_rparams_0.num_nodes_0, g_rparams_0.lambda_scale_0, g_rparams_0.k_neighbors_0);
        var p_seed_1 : vec3<f32> = p_seed_0 - vec3<f32>(_S43.phi_0) * (_S43.grad_0 / vec3<f32>(max(length(_S43.grad_0), 9.99999997475242708e-07f)));
        var _S44 : f32 = rand01_0(&(rng_1));
        st_0.pos_age_0 = vec4<f32>(p_seed_1, _S44 * (g_rparams_0.max_age_0 * 0.34999999403953552f));
        st_0.vel_speed_0 = vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f);
        k_0 = i32(0);
        loop
        {
            if((k_0 < i32(8)))
            {
            }
            else
            {
                break;
            }
            tr_0.pts_0[k_0] = vec4<f32>(p_seed_1, _S43.curvature_0);
            k_0 = k_0 + i32(1);
        }
        g_states_0[pid_2].pos_age_0 = st_0.pos_age_0;
        g_states_0[pid_2].vel_speed_0 = st_0.vel_speed_0;
        g_trails_0[pid_2].pts_0 = tr_0.pts_0;
        var _S45 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
        return;
    }
    var x_3 : vec3<f32> = st_0.pos_age_0.xyz;
    var _S46 : SDFSample_0 = eval_pat_sdf_0(x_3, g_rparams_0.num_nodes_0, g_rparams_0.lambda_scale_0, g_rparams_0.k_neighbors_0);
    var n_0 : vec3<f32> = _S46.grad_0 / vec3<f32>(max(length(_S46.grad_0), 9.99999997475242708e-07f));
    var c_0 : vec3<f32> = curl_noise_0(x_3 * vec3<f32>(g_rparams_0.noise_freq_0) + vec3<f32>(0.0f, 0.0f, g_rparams_0.time_0 * 0.25f));
    var v_tan_0 : vec3<f32> = cross(n_0, g_rparams_0.guide_vec_0.xyz) + vec3<f32>(g_rparams_0.guide_vec_0.w) * (c_0 - vec3<f32>(dot(c_0, n_0)) * n_0);
    var x_pred_0 : vec3<f32> = x_3 + vec3<f32>(g_rparams_0.dt_0) * v_tan_0;
    var _S47 : SDFSample_0 = eval_pat_sdf_0(x_pred_0, g_rparams_0.num_nodes_0, g_rparams_0.lambda_scale_0, g_rparams_0.k_neighbors_0);
    var x_new_0 : vec3<f32> = x_pred_0 - vec3<f32>(_S47.phi_0) * (_S47.grad_0 / vec3<f32>(max(length(_S47.grad_0), 9.99999997475242708e-07f)));
    if(((length(x_new_0 - x_3)) > 0.045000001788139343f))
    {
        need_reset_0 = true;
    }
    else
    {
        need_reset_0 = ((abs(_S47.phi_0)) > 0.070000000298023224f);
    }
    if(need_reset_0)
    {
        k_0 = i32(0);
        loop
        {
            if((k_0 < i32(8)))
            {
            }
            else
            {
                break;
            }
            tr_0.pts_0[k_0] = vec4<f32>(x_new_0, _S47.curvature_0);
            k_0 = k_0 + i32(1);
        }
        st_0.pos_age_0 = vec4<f32>(x_new_0, 0.0f);
        st_0.vel_speed_0 = vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f);
    }
    else
    {
        k_0 = i32(7);
        loop
        {
            if((k_0 >= i32(1)))
            {
            }
            else
            {
                break;
            }
            var _S48 : i32 = k_0 - i32(1);
            tr_0.pts_0[k_0] = tr_0.pts_0[_S48];
            k_0 = _S48;
        }
        tr_0.pts_0[i32(0)] = vec4<f32>(x_new_0, _S47.curvature_0);
        st_0.pos_age_0 = vec4<f32>(x_new_0, st_0.pos_age_0.w + g_rparams_0.dt_0);
        st_0.vel_speed_0 = vec4<f32>(v_tan_0, length(v_tan_0));
    }
    g_states_0[pid_2].pos_age_0 = st_0.pos_age_0;
    g_states_0[pid_2].vel_speed_0 = st_0.vel_speed_0;
    g_trails_0[pid_2].pts_0 = tr_0.pts_0;
    var _S49 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(2));
    return;
}

struct RibbonVSOut_0
{
    @builtin(position) pos_0 : vec4<f32>,
    @location(0) world_pos_0 : vec3<f32>,
    @location(1) tangent_0 : vec3<f32>,
    @location(2) uv_0 : vec2<f32>,
    @location(3) speed_0 : f32,
    @location(4) curvature_1 : f32,
    @location(5) life_alpha_0 : f32,
};

@vertex
fn vs_ribbon(@builtin(vertex_index) vid_0 : u32, @builtin(instance_index) iid_0 : u32) -> RibbonVSOut_0
{
    var o_0 : RibbonVSOut_0;
    var seg_0 : u32 = (vid_0 >> (u32(1)));
    var side_0 : f32;
    if(((vid_0 & (u32(1)))) == u32(0))
    {
        side_0 = -1.0f;
    }
    else
    {
        side_0 = 1.0f;
    }
    var st_1 : ParticleState_std430_0 = g_render_states_0[iid_0];
    var _S50 : vec4<f32> = g_render_trails_0[iid_0].pts_0[seg_0];
    var p_4 : vec3<f32> = g_render_trails_0[iid_0].pts_0[seg_0].xyz;
    var _S51 : i32 = i32(seg_0);
    var tangent_1 : vec3<f32> = g_render_trails_0[iid_0].pts_0[max(_S51 - i32(1), i32(0))].xyz - g_render_trails_0[iid_0].pts_0[min(_S51 + i32(1), i32(7))].xyz;
    var t_len_0 : f32 = length(tangent_1);
    var tangent_2 : vec3<f32>;
    if((t_len_0 > 9.99999997475242708e-07f))
    {
        tangent_2 = tangent_1 / vec3<f32>(t_len_0);
    }
    else
    {
        tangent_2 = vec3<f32>(1.0f, 0.0f, 0.0f);
    }
    var side_vec_0 : vec3<f32> = cross(tangent_2, normalize(g_rparams_0.cam_pos_0.xyz - p_4));
    var sv_len_0 : f32 = length(side_vec_0);
    var side_vec_1 : vec3<f32>;
    if((sv_len_0 > 9.99999997475242708e-07f))
    {
        side_vec_1 = side_vec_0 / vec3<f32>(sv_len_0);
    }
    else
    {
        side_vec_1 = vec3<f32>(0.0f, 1.0f, 0.0f);
    }
    var along_0 : f32 = f32(seg_0) / 7.0f;
    var taper_0 : f32 = sin(clamp(along_0, 0.019999999552965164f, 0.98000001907348633f) * 3.1415927410125732f);
    var _S52 : f32 = st_1.pos_age_0.w;
    var age_fade_0 : f32 = clamp(_S52 / 0.15000000596046448f, 0.0f, 1.0f) * clamp((g_rparams_0.max_age_0 - _S52) / 0.25f, 0.0f, 1.0f);
    var valid_len_0 : f32;
    if(((length(g_render_trails_0[iid_0].pts_0[i32(0)].xyz - g_render_trails_0[iid_0].pts_0[i32(7)].xyz)) < 0.2199999988079071f))
    {
        valid_len_0 = 1.0f;
    }
    else
    {
        valid_len_0 = 0.0f;
    }
    var world_pos_1 : vec3<f32> = p_4 + side_vec_1 * vec3<f32>((side_0 * (g_rparams_0.ribbon_width_0 * taper_0 * (0.34999999403953552f + 0.64999997615814209f * age_fade_0) * valid_len_0)));
    o_0.pos_0 = (((vec4<f32>(world_pos_1, 1.0f)) * (mat4x4<f32>(g_rparams_0.view_proj_0.data_0[i32(0)][i32(0)], g_rparams_0.view_proj_0.data_0[i32(1)][i32(0)], g_rparams_0.view_proj_0.data_0[i32(2)][i32(0)], g_rparams_0.view_proj_0.data_0[i32(3)][i32(0)], g_rparams_0.view_proj_0.data_0[i32(0)][i32(1)], g_rparams_0.view_proj_0.data_0[i32(1)][i32(1)], g_rparams_0.view_proj_0.data_0[i32(2)][i32(1)], g_rparams_0.view_proj_0.data_0[i32(3)][i32(1)], g_rparams_0.view_proj_0.data_0[i32(0)][i32(2)], g_rparams_0.view_proj_0.data_0[i32(1)][i32(2)], g_rparams_0.view_proj_0.data_0[i32(2)][i32(2)], g_rparams_0.view_proj_0.data_0[i32(3)][i32(2)], g_rparams_0.view_proj_0.data_0[i32(0)][i32(3)], g_rparams_0.view_proj_0.data_0[i32(1)][i32(3)], g_rparams_0.view_proj_0.data_0[i32(2)][i32(3)], g_rparams_0.view_proj_0.data_0[i32(3)][i32(3)]))));
    o_0.world_pos_0 = world_pos_1;
    o_0.tangent_0 = tangent_2;
    o_0.uv_0 = vec2<f32>(along_0, 0.5f + 0.5f * side_0);
    o_0.speed_0 = st_1.vel_speed_0.w;
    o_0.curvature_1 = _S50.w;
    o_0.life_alpha_0 = taper_0 * age_fade_0;
    return o_0;
}

struct pixelOutput_0
{
    @location(0) output_0 : vec4<f32>,
};

struct pixelInput_0
{
    @location(0) world_pos_2 : vec3<f32>,
    @location(1) tangent_3 : vec3<f32>,
    @location(2) uv_1 : vec2<f32>,
    @location(3) speed_1 : f32,
    @location(4) curvature_2 : f32,
    @location(5) life_alpha_1 : f32,
};

@fragment
// ribbon fragment
fn fs_ribbon( _S53 : pixelInput_0, @builtin(position) pos_1 : vec4<f32>) -> pixelOutput_0
{
    var V_0 : vec3<f32> = normalize(g_rparams_0.cam_pos_0.xyz - _S53.world_pos_2);
    var T_0 : vec3<f32> = normalize(_S53.tangent_3);
    var L1_0 : vec3<f32> = normalize(vec3<f32>(0.60000002384185791f, 0.80000001192092896f, 0.5f));
    var t_dot_h1_0 : f32 = dot(T_0, normalize(L1_0 + V_0));
    var t_dot_h2_0 : f32 = dot(T_0, normalize(normalize(vec3<f32>(-0.69999998807907104f, 0.30000001192092896f, -0.60000002384185791f)) + V_0));
    var t_dot_l_0 : f32 = dot(T_0, L1_0);
    var base_col_0 : vec3<f32> = mix(vec3<f32>(0.0f, 0.85000002384185791f, 1.0f), vec3<f32>(1.0f, 0.56000000238418579f, 0.019999999552965164f), vec3<f32>(clamp(smoothstep(0.9100000262260437f, 0.99900001287460327f, abs(_S53.curvature_2)) * 0.77999997138977051f + smoothstep(0.25f, 0.95999997854232788f, _S53.curvature_2) * 0.2800000011920929f, 0.0f, 1.0f)));
    var core_0 : f32 = smoothstep(0.0f, 0.41999998688697815f, 1.0f - abs(_S53.uv_1.y * 2.0f - 1.0f));
    var col_0 : vec3<f32> = base_col_0 * vec3<f32>((0.10000000149011612f + 0.5f * sqrt(max(1.0f - t_dot_l_0 * t_dot_l_0, 0.0f)))) + mix(base_col_0, vec3<f32>(1.0f, 0.95999997854232788f, 0.87999999523162842f), vec3<f32>(0.44999998807907104f)) * vec3<f32>((pow(sqrt(max(1.0f - t_dot_h1_0 * t_dot_h1_0, 0.0f)), 48.0f) * 0.94999998807907104f * 0.36000001430511475f)) + base_col_0 * vec3<f32>((pow(sqrt(max(1.0f - t_dot_h2_0 * t_dot_h2_0, 0.0f)), 24.0f) * 0.44999998807907104f * 0.2800000011920929f)) + base_col_0 * vec3<f32>((0.14000000059604645f * (0.40000000596046448f + 0.60000002384185791f * clamp(_S53.speed_1 * 0.44999998807907104f, 0.0f, 1.0f)) * core_0));
    var alpha_0 : f32 = clamp(_S53.life_alpha_1 * core_0, 0.0f, 1.0f);
    if((alpha_0 < 0.019999999552965164f))
    {
        discard;
    }
    var _S54 : pixelOutput_0 = pixelOutput_0( vec4<f32>(col_0 * vec3<f32>(alpha_0), alpha_0) );
    return _S54;
}

