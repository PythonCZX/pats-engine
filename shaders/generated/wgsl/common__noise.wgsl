@binding(20) @group(0) var<storage, read_write> g_noise_out_0 : array<vec4<f32>>;

// generated
fn permute4_0( x_0 : vec4<f32>) -> vec4<f32>
{
    return (((((x_0 * vec4<f32>(34.0f) + vec4<f32>(1.0f)) * x_0)) % ((vec4<f32>(289.0f)))));
}

fn taylor_inv_sqrt_0( r_0 : vec4<f32>) -> vec4<f32>
{
    return vec4<f32>(1.7928428649902344f) - vec4<f32>(0.85373473167419434f) * r_0;
}

fn snoise3d_0( v_0 : vec3<f32>) -> f32
{
    const _S1 : vec3<f32> = vec3<f32>(0.3333333432674408f, 0.3333333432674408f, 0.3333333432674408f);
    var i_0 : vec3<f32> = floor(v_0 + vec3<f32>(dot(v_0, _S1)));
    const _S2 : vec3<f32> = vec3<f32>(0.1666666716337204f, 0.1666666716337204f, 0.1666666716337204f);
    var x0_0 : vec3<f32> = v_0 - i_0 + vec3<f32>(dot(i_0, _S2));
    var g_0 : vec3<f32> = step(x0_0.yzx, x0_0.xyz);
    var _S3 : vec3<f32> = g_0.xyz;
    var _S4 : vec3<f32> = (vec3<f32>(1.0f) - g_0).zxy;
    var _S5 : vec3<f32> = min(_S3, _S4);
    var _S6 : vec3<f32> = max(_S3, _S4);
    var x1_0 : vec3<f32> = x0_0 - _S5 + _S2;
    var x2_0 : vec3<f32> = x0_0 - _S6 + _S1;
    var x3_0 : vec3<f32> = x0_0 - vec3<f32>(0.5f, 0.5f, 0.5f);
    var i_1 : vec3<f32> = ((((i_0)) % ((vec3<f32>(289.0f)))));
    var p_0 : vec4<f32> = permute4_0(permute4_0(permute4_0(vec4<f32>(i_1.z) + vec4<f32>(0.0f, _S5.z, _S6.z, 1.0f)) + vec4<f32>(i_1.y) + vec4<f32>(0.0f, _S5.y, _S6.y, 1.0f)) + vec4<f32>(i_1.x) + vec4<f32>(0.0f, _S5.x, _S6.x, 1.0f));
    var ns_0 : vec3<f32> = vec3<f32>(0.1428571492433548f) * vec3<f32>(2.0f, 0.5f, 1.0f) - vec3<f32>(0.0f, 1.0f, 0.0f);
    var _S7 : vec4<f32> = vec4<f32>(ns_0.z);
    var j_0 : vec4<f32> = p_0 - vec4<f32>(49.0f) * floor(p_0 * _S7 * _S7);
    var x_1 : vec4<f32> = floor(j_0 * _S7);
    var _S8 : vec4<f32> = vec4<f32>(ns_0.x);
    var _S9 : vec4<f32> = ns_0.yyyy;
    var x_2 : vec4<f32> = x_1 * _S8 + _S9;
    var y_0 : vec4<f32> = floor(j_0 - vec4<f32>(7.0f) * x_1) * _S8 + _S9;
    var _S10 : vec4<f32> = vec4<f32>(1.0f);
    var h_0 : vec4<f32> = _S10 - abs(x_2) - abs(y_0);
    var b0_0 : vec4<f32> = vec4<f32>(x_2.xy, y_0.xy);
    var b1_0 : vec4<f32> = vec4<f32>(x_2.zw, y_0.zw);
    var _S11 : vec4<f32> = vec4<f32>(2.0f);
    var sh_0 : vec4<f32> = - step(h_0, vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f));
    var a0_0 : vec4<f32> = b0_0.xzyw + (floor(b0_0) * _S11 + _S10).xzyw * sh_0.xxyy;
    var a1_0 : vec4<f32> = b1_0.xzyw + (floor(b1_0) * _S11 + _S10).xzyw * sh_0.zzww;
    var p0_0 : vec3<f32> = vec3<f32>(a0_0.xy, h_0.x);
    var p1_0 : vec3<f32> = vec3<f32>(a0_0.zw, h_0.y);
    var p2_0 : vec3<f32> = vec3<f32>(a1_0.xy, h_0.z);
    var p3_0 : vec3<f32> = vec3<f32>(a1_0.zw, h_0.w);
    var norm_0 : vec4<f32> = taylor_inv_sqrt_0(vec4<f32>(dot(p0_0, p0_0), dot(p1_0, p1_0), dot(p2_0, p2_0), dot(p3_0, p3_0)));
    var _S12 : vec4<f32> = max(vec4<f32>(0.60000002384185791f) - vec4<f32>(dot(x0_0, x0_0), dot(x1_0, x1_0), dot(x2_0, x2_0), dot(x3_0, x3_0)), vec4<f32>(0.0f));
    var m_0 : vec4<f32> = _S12 * _S12;
    return 42.0f * dot(m_0 * m_0, vec4<f32>(dot(p0_0 * vec3<f32>(norm_0.x), x0_0), dot(p1_0 * vec3<f32>(norm_0.y), x1_0), dot(p2_0 * vec3<f32>(norm_0.z), x2_0), dot(p3_0 * vec3<f32>(norm_0.w), x3_0)));
}

fn potential_vec_0( p_1 : vec3<f32>) -> vec3<f32>
{
    return vec3<f32>(snoise3d_0(p_1 + vec3<f32>(0.0f, 13.699999809265137f, 29.299999237060547f)), snoise3d_0(p_1 + vec3<f32>(41.200000762939453f, 5.0999999046325684f, 17.899999618530273f)), snoise3d_0(p_1 + vec3<f32>(23.799999237060547f, 67.400001525878906f, 3.5999999046325684f)));
}

fn curl_noise_0( p_2 : vec3<f32>) -> vec3<f32>
{
    const _S13 : vec3<f32> = vec3<f32>(0.0099999997764825821f, 0.0f, 0.0f);
    var px1_0 : vec3<f32> = potential_vec_0(p_2 + _S13);
    var px0_0 : vec3<f32> = potential_vec_0(p_2 - _S13);
    const _S14 : vec3<f32> = vec3<f32>(0.0f, 0.0099999997764825821f, 0.0f);
    var py1_0 : vec3<f32> = potential_vec_0(p_2 + _S14);
    var py0_0 : vec3<f32> = potential_vec_0(p_2 - _S14);
    const _S15 : vec3<f32> = vec3<f32>(0.0f, 0.0f, 0.0099999997764825821f);
    var pz1_0 : vec3<f32> = potential_vec_0(p_2 + _S15);
    var pz0_0 : vec3<f32> = potential_vec_0(p_2 - _S15);
    return vec3<f32>((py1_0.z - py0_0.z) * 50.0f - (pz1_0.y - pz0_0.y) * 50.0f, (pz1_0.x - pz0_0.x) * 50.0f - (px1_0.z - px0_0.z) * 50.0f, (px1_0.y - px0_0.y) * 50.0f - (py1_0.x - py0_0.x) * 50.0f);
}

@compute
@workgroup_size(64, 1, 1)
fn noise_probe(@builtin(global_invocation_id) tid_0 : vec3<u32>)
{
    var _S16 : u32 = tid_0.x;
    var p_3 : vec3<f32> = vec3<f32>(f32(_S16) * 0.05000000074505806f, 0.30000001192092896f, -0.69999998807907104f);
    g_noise_out_0[_S16] = vec4<f32>(curl_noise_0(p_3), snoise3d_0(p_3));
    return;
}

