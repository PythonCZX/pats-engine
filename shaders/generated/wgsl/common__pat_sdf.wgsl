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

@binding(0) @group(0) var<uniform> g_cfg_0 : EvalConfig_std140_0;
@binding(6) @group(0) var<storage, read_write> g_counters_0 : array<atomic<u32>>;

struct QueryOutput_std430_0
{
    @align(16) grad_sdf_0 : vec4<f32>,
};

@binding(5) @group(0) var<storage, read_write> g_outputs_0 : array<QueryOutput_std430_0>;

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
    var _S1 : u32 = atomicAdd(&(g_counters_0[i32(0)]), u32(1));
    var out_val_0 : QueryOutput_0;
    out_val_0.grad_sdf_0 = vec4<f32>(0.0f, 0.0f, 0.0f, 0.0f);
    g_outputs_0[idx_0].grad_sdf_0 = out_val_0.grad_sdf_0;
    return;
}

