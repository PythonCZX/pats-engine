struct CompositeParams_std140_0
{
    @align(16) width_0 : u32,
    @align(4) height_0 : u32,
    @align(8) mode_id_0 : u32,
    @align(4) gpu_us_int_0 : u32,
    @align(16) query_count_0 : u32,
    @align(4) mqueries_x100_0 : u32,
    @align(8) accum_frames_0 : u32,
    @align(4) flags_0 : u32,
};

@binding(0) @group(0) var<uniform> g_cparams_0 : CompositeParams_std140_0;
@binding(1) @group(0) var g_hdr_tex_0 : texture_2d<f32>;

struct VSOut_0
{
    @builtin(position) pos_0 : vec4<f32>,
    @location(0) uv_0 : vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vid_0 : u32) -> VSOut_0
{
    var _S1 : f32 = f32((((vid_0 << (u32(1)))) & (u32(2))));
    var _S2 : f32 = f32((vid_0 & (u32(2))));
    var o_0 : VSOut_0;
    o_0.uv_0 = vec2<f32>(_S1, _S2);
    o_0.pos_0 = vec4<f32>(_S1 * 2.0f - 1.0f, 1.0f - _S2 * 2.0f, 0.0f, 1.0f);
    return o_0;
}

fn aces_filmic_0( x_0 : vec3<f32>) -> vec3<f32>
{
    return clamp(x_0 * (vec3<f32>(2.5099999904632568f) * x_0 + vec3<f32>(0.029999999329447746f)) / (x_0 * (vec3<f32>(2.4300000667572021f) * x_0 + vec3<f32>(0.5899999737739563f)) + vec3<f32>(0.14000000059604645f)), vec3<f32>(0.0f), vec3<f32>(1.0f));
}

fn seg_box_0( p_0 : vec2<f32>,  c_0 : vec2<f32>,  half_sz_0 : vec2<f32>) -> f32
{
    var d_0 : vec2<f32> = abs(p_0 - c_0) - half_sz_0;
    var _S3 : bool;
    if(((d_0.x) <= 0.0f))
    {
        _S3 = ((d_0.y) <= 0.0f);
    }
    else
    {
        _S3 = false;
    }
    var _S4 : f32;
    if(_S3)
    {
        _S4 = 1.0f;
    }
    else
    {
        _S4 = 0.0f;
    }
    return _S4;
}

fn draw_digit_0( digit_0 : u32,  p_1 : vec2<f32>) -> f32
{
    var masks_0 : array<u32, i32(10)> = array<u32, i32(10)>( u32(63), u32(6), u32(91), u32(79), u32(102), u32(109), u32(125), u32(7), u32(127), u32(111) );
    var _S5 : u32 = min(digit_0, u32(9));
    var v_0 : f32;
    if((((masks_0[_S5]) & (u32(1)))) != u32(0))
    {
        v_0 = max(0.0f, seg_box_0(p_1, vec2<f32>(0.5f, 0.11999999731779099f), vec2<f32>(0.2800000011920929f, 0.059999998658895493f)));
    }
    else
    {
        v_0 = 0.0f;
    }
    if((((masks_0[_S5]) & (u32(2)))) != u32(0))
    {
        v_0 = max(v_0, seg_box_0(p_1, vec2<f32>(0.80000001192092896f, 0.30000001192092896f), vec2<f32>(0.070000000298023224f, 0.18000000715255737f)));
    }
    if((((masks_0[_S5]) & (u32(4)))) != u32(0))
    {
        v_0 = max(v_0, seg_box_0(p_1, vec2<f32>(0.80000001192092896f, 0.69999998807907104f), vec2<f32>(0.070000000298023224f, 0.18000000715255737f)));
    }
    if((((masks_0[_S5]) & (u32(8)))) != u32(0))
    {
        v_0 = max(v_0, seg_box_0(p_1, vec2<f32>(0.5f, 0.87999999523162842f), vec2<f32>(0.2800000011920929f, 0.059999998658895493f)));
    }
    if((((masks_0[_S5]) & (u32(16)))) != u32(0))
    {
        v_0 = max(v_0, seg_box_0(p_1, vec2<f32>(0.20000000298023224f, 0.69999998807907104f), vec2<f32>(0.070000000298023224f, 0.18000000715255737f)));
    }
    if((((masks_0[_S5]) & (u32(32)))) != u32(0))
    {
        v_0 = max(v_0, seg_box_0(p_1, vec2<f32>(0.20000000298023224f, 0.30000001192092896f), vec2<f32>(0.070000000298023224f, 0.18000000715255737f)));
    }
    if((((masks_0[_S5]) & (u32(64)))) != u32(0))
    {
        v_0 = max(v_0, seg_box_0(p_1, vec2<f32>(0.5f, 0.5f), vec2<f32>(0.2800000011920929f, 0.059999998658895493f)));
    }
    return v_0;
}

fn draw_uint_0( val_0 : u32,  px_0 : vec2<f32>,  origin_0 : vec2<f32>,  cell_sz_0 : vec2<f32>,  num_digits_0 : u32) -> f32
{
    var _S6 : i32 = i32(num_digits_0) - i32(1);
    var hit_0 : f32 = 0.0f;
    var i_0 : i32 = _S6;
    var tmp_0 : u32 = val_0;
    loop
    {
        if((i_0 >= i32(0)))
        {
        }
        else
        {
            break;
        }
        var d_1 : u32 = tmp_0 % u32(10);
        var tmp_1 : u32 = tmp_0 / u32(10);
        var lp_0 : vec2<f32> = (px_0 - (origin_0 + vec2<f32>(f32(i_0) * cell_sz_0.x, 0.0f))) / cell_sz_0;
        var _S7 : f32 = lp_0.x;
        var _S8 : bool;
        if((_S7 >= 0.0f))
        {
            _S8 = (_S7 <= 1.0f);
        }
        else
        {
            _S8 = false;
        }
        var _S9 : bool;
        if(_S8)
        {
            _S9 = ((lp_0.y) >= 0.0f);
        }
        else
        {
            _S9 = false;
        }
        var _S10 : bool;
        if(_S9)
        {
            _S10 = ((lp_0.y) <= 1.0f);
        }
        else
        {
            _S10 = false;
        }
        if(_S10)
        {
            hit_0 = max(hit_0, draw_digit_0(d_1, lp_0));
        }
        i_0 = i_0 - i32(1);
        tmp_0 = tmp_1;
    }
    return hit_0;
}

struct pixelOutput_0
{
    @location(0) output_0 : vec4<f32>,
};

struct pixelInput_0
{
    @location(0) uv_1 : vec2<f32>,
};

@fragment
// fragment entry
fn fs_main( _S11 : pixelInput_0, @builtin(position) pos_1 : vec4<f32>) -> pixelOutput_0
{
    var _S12 : vec2<f32> = pos_1.xy;
    var _S13 : vec3<i32> = vec3<i32>(clamp(vec2<i32>(_S12), vec2<i32>(i32(0), i32(0)), vec2<i32>(i32(g_cparams_0.width_0) - i32(1), i32(g_cparams_0.height_0) - i32(1))), i32(0));
    var ldr_0 : vec3<f32> = pow(aces_filmic_0((textureLoad((g_hdr_tex_0), ((_S13)).xy, ((_S13)).z)).xyz), vec3<f32>(0.45454543828964233f, 0.45454543828964233f, 0.45454543828964233f));
    var ldr_1 : vec3<f32>;
    if((((g_cparams_0.flags_0) & (u32(1)))) != u32(0))
    {
        var v_uv_0 : vec2<f32> = _S11.uv_1 * vec2<f32>(2.0f) - vec2<f32>(1.0f);
        ldr_1 = ldr_0 * vec3<f32>(clamp(1.0f - 0.11999999731779099f * dot(v_uv_0, v_uv_0), 0.75f, 1.0f));
    }
    else
    {
        ldr_1 = ldr_0;
    }
    if((((g_cparams_0.flags_0) & (u32(1)))) != u32(0))
    {
        var _S14 : f32 = _S12.x;
        var _S15 : bool;
        if((_S14 >= 12.0f))
        {
            _S15 = (_S14 <= 264.0f);
        }
        else
        {
            _S15 = false;
        }
        if(_S15)
        {
            _S15 = ((_S12.y) >= 12.0f);
        }
        else
        {
            _S15 = false;
        }
        if(_S15)
        {
            _S15 = ((_S12.y) <= 46.0f);
        }
        else
        {
            _S15 = false;
        }
        if(_S15)
        {
            var _S16 : vec3<f32> = mix(ldr_1, vec3<f32>(0.05000000074505806f, 0.079999998211860657f, 0.11999999731779099f), vec3<f32>(0.77999997138977051f));
            var mode_col_0 : vec3<f32>;
            if((g_cparams_0.mode_id_0) == u32(0))
            {
                mode_col_0 = vec3<f32>(0.25f, 0.87999999523162842f, 1.0f);
            }
            else
            {
                if((g_cparams_0.mode_id_0) == u32(1))
                {
                    ldr_1 = vec3<f32>(1.0f, 0.68000000715255737f, 0.2199999988079071f);
                }
                else
                {
                    ldr_1 = vec3<f32>(0.92000001668930054f, 0.36000001430511475f, 0.94999998807907104f);
                }
                mode_col_0 = ldr_1;
            }
            if((_S14 >= 18.0f))
            {
                _S15 = (_S14 <= 30.0f);
            }
            else
            {
                _S15 = false;
            }
            if(_S15)
            {
                _S15 = ((_S12.y) >= 18.0f);
            }
            else
            {
                _S15 = false;
            }
            if(_S15)
            {
                _S15 = ((_S12.y) <= 40.0f);
            }
            else
            {
                _S15 = false;
            }
            if(_S15)
            {
                ldr_1 = mode_col_0;
            }
            else
            {
                ldr_1 = _S16;
            }
            const _S17 : vec2<f32> = vec2<f32>(12.0f, 20.0f);
            ldr_1 = mix(ldr_1, vec3<f32>(0.92000001668930054f, 0.98000001907348633f, 1.0f), vec3<f32>(max(draw_uint_0(g_cparams_0.gpu_us_int_0, _S12, vec2<f32>(38.0f, 19.0f), _S17, u32(7)), draw_uint_0(g_cparams_0.query_count_0 / u32(1000), _S12, vec2<f32>(140.0f, 19.0f), _S17, u32(6)))));
        }
    }
    var _S18 : pixelOutput_0 = pixelOutput_0( vec4<f32>(ldr_1, 1.0f) );
    return _S18;
}

