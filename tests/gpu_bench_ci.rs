use std::path::Path;

use bytemuck::{Pod, Zeroable};
use pat_sdf_gpu::asset_loader::{BvhNode, TorusPrimitive};
use serde::Deserialize;
use wgpu::util::DeviceExt;

#[derive(Deserialize)]
struct GtFixture {
    shape: String,
    num_queries: usize,
    queries: Vec<[f32; 3]>,
    sdf: Vec<f32>,
    grad: Vec<[f32; 3]>,
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct EvalConfig {
    num_queries: u32,
    num_tori: u32,
    num_nodes: u32,
    lambda_scale: f32,
    h_max: f32,
    k_neighbors: u32,
    pad0: u32,
    pad1: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct QueryInput {
    pos_pad: [f32; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct QueryOutput {
    grad_sdf: [f32; 4],
}

fn eval_pat_fixture_on_gpu(fixture_path: &Path) -> (f64, f64) {
    let raw = std::fs::read_to_string(fixture_path)
        .unwrap_or_else(|e| panic!("failed reading {}: {e}", fixture_path.display()));
    let gt: GtFixture = serde_json::from_str(&raw).expect("valid GT fixture json");

    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor {
        backends: wgpu::Backends::VULKAN,
        ..wgpu::InstanceDescriptor::new_without_display_handle()
    });
    let adapters = pollster::block_on(instance.enumerate_adapters(wgpu::Backends::VULKAN));
    for a in &adapters {
        eprintln!("Adapter: {:?} limits={:?}", a.get_info(), a.limits());
    }
    let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
        power_preference: wgpu::PowerPreference::HighPerformance,
        force_fallback_adapter: false,
        compatible_surface: None,
        apply_limit_buckets: false,
    }))
    .or_else(|_| {
        pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::LowPower,
            force_fallback_adapter: true,
            compatible_surface: None,
            apply_limit_buckets: false,
        }))
    })
    .expect("headlessly acquired wgpu adapter");
    eprintln!("Selected adapter: {:?}", adapter.get_info());

    let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
        label: Some("headless_ci_device"),
        required_features: wgpu::Features::empty(),
        required_limits: wgpu::Limits::default(),
        memory_hints: wgpu::MemoryHints::Performance,
        trace: wgpu::Trace::Off,
        experimental_features: wgpu::ExperimentalFeatures::disabled(),
    }))
    .expect("create wgpu device");

    let wgsl = include_str!("../shaders/generated/wgsl/common__pat_sdf.wgsl");
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some("pat_sdf_shader"),
        source: wgpu::ShaderSource::Wgsl(wgsl.into()),
    });

    let dummy_tori = [TorusPrimitive::zeroed()];
    let dummy_nodes = [BvhNode::zeroed()];
    let dummy_points = [[0.0f32; 4]];

    let query_inputs: Vec<QueryInput> = gt
        .queries
        .iter()
        .map(|p| QueryInput {
            pos_pad: [p[0], p[1], p[2], 0.0],
        })
        .collect();

    let cfg = EvalConfig {
        num_queries: gt.num_queries as u32,
        num_tori: 1,
        num_nodes: 1,
        lambda_scale: 1.0,
        h_max: 0.1,
        k_neighbors: 16,
        pad0: 0,
        pad1: 0,
    };

    let cfg_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("cfg"),
        contents: bytemuck::bytes_of(&cfg),
        usage: wgpu::BufferUsages::UNIFORM,
    });
    let tori_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("tori"),
        contents: bytemuck::cast_slice(&dummy_tori),
        usage: wgpu::BufferUsages::STORAGE,
    });
    let node_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("nodes"),
        contents: bytemuck::cast_slice(&dummy_nodes),
        usage: wgpu::BufferUsages::STORAGE,
    });
    let pts_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("points"),
        contents: bytemuck::cast_slice(&dummy_points),
        usage: wgpu::BufferUsages::STORAGE,
    });
    let q_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("queries"),
        contents: bytemuck::cast_slice(&query_inputs),
        usage: wgpu::BufferUsages::STORAGE,
    });

    let out_size = (gt.num_queries * std::mem::size_of::<QueryOutput>()) as u64;
    let out_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("outputs"),
        size: out_size,
        usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC,
        mapped_at_creation: false,
    });
    let readback_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("readback"),
        size: out_size,
        usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    let counter_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("counters"),
        contents: bytemuck::cast_slice(&[0u32; 4]),
        usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_SRC,
    });

    let bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
        label: Some("pat_eval_bgl"),
        entries: &[
            wgpu::BindGroupLayoutEntry {
                binding: 0,
                visibility: wgpu::ShaderStages::COMPUTE,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Uniform,
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
            wgpu::BindGroupLayoutEntry {
                binding: 1,
                visibility: wgpu::ShaderStages::COMPUTE,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Storage { read_only: true },
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
            wgpu::BindGroupLayoutEntry {
                binding: 2,
                visibility: wgpu::ShaderStages::COMPUTE,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Storage { read_only: true },
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
            wgpu::BindGroupLayoutEntry {
                binding: 3,
                visibility: wgpu::ShaderStages::COMPUTE,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Storage { read_only: true },
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
            wgpu::BindGroupLayoutEntry {
                binding: 4,
                visibility: wgpu::ShaderStages::COMPUTE,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Storage { read_only: true },
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
            wgpu::BindGroupLayoutEntry {
                binding: 5,
                visibility: wgpu::ShaderStages::COMPUTE,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Storage { read_only: false },
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
            wgpu::BindGroupLayoutEntry {
                binding: 6,
                visibility: wgpu::ShaderStages::COMPUTE,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Storage { read_only: false },
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            },
        ],
    });

    let bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
        label: Some("pat_eval_bg"),
        layout: &bgl,
        entries: &[
            wgpu::BindGroupEntry { binding: 0, resource: cfg_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 1, resource: tori_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 2, resource: node_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 3, resource: pts_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 4, resource: q_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 5, resource: out_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 6, resource: counter_buf.as_entire_binding() },
        ],
    });

    let pl_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
        label: Some("pat_eval_pl_layout"),
        bind_group_layouts: &[Some(&bgl)],
        immediate_size: 0,
    });
    let pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
        label: Some("pat_eval_pipeline"),
        layout: Some(&pl_layout),
        module: &shader,
        entry_point: Some("eval_sdf_batch"),
        compilation_options: Default::default(),
        cache: None,
    });

    let mut encoder = device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
        label: Some("pat_eval_encoder"),
    });
    {
        let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
            label: Some("pat_eval_pass"),
            timestamp_writes: None,
        });
        cpass.set_pipeline(&pipeline);
        cpass.set_bind_group(0, &bg, &[]);
        cpass.dispatch_workgroups((gt.num_queries as u32 + 63) / 64, 1, 1);
    }
    encoder.copy_buffer_to_buffer(&out_buf, 0, &readback_buf, 0, out_size);
    queue.submit(Some(encoder.finish()));

    let slice = readback_buf.slice(..);
    let (tx, rx) = std::sync::mpsc::channel();
    slice.map_async(wgpu::MapMode::Read, move |res| {
        tx.send(res).unwrap();
    });
    device.poll(wgpu::PollType::wait_indefinitely()).unwrap();
    rx.recv().unwrap().unwrap();

    let view = slice.get_mapped_range().expect("map readback buffer range");
    let results: &[QueryOutput] = bytemuck::cast_slice(&view);

    let mut sq_err = 0.0f64;
    let mut eikonal_err = 0.0f64;
    for (i, res) in results.iter().enumerate() {
        let phi = res.grad_sdf[3] as f64;
        let diff = phi - gt.sdf[i] as f64;
        sq_err += diff * diff;

        let gx = res.grad_sdf[0] as f64;
        let gy = res.grad_sdf[1] as f64;
        let gz = res.grad_sdf[2] as f64;
        let gnorm = (gx * gx + gy * gy + gz * gz).sqrt();
        eikonal_err += (gnorm - 1.0).abs();
    }
    let _ = gt.shape;
    let _ = gt.grad;

    let rmse = (sq_err / gt.num_queries as f64).sqrt();
    let mean_eikonal = eikonal_err / gt.num_queries as f64;
    (rmse, mean_eikonal)
}

#[test]
fn test_analytical_sphere_and_torus_sdf_accuracy() {
    let (sphere_rmse, sphere_eik) = eval_pat_fixture_on_gpu(Path::new("data/fixtures/sphere_gt_10k.json"));
    assert!(
        sphere_rmse < 1e-3,
        "sphere RMSE {sphere_rmse} >= 1e-3 (expected fail until LBVH + Torus SDF kernel works)"
    );
    assert!(
        sphere_eik < 0.05,
        "sphere eikonality error {sphere_eik} >= 0.05"
    );

    let (torus_rmse, torus_eik) = eval_pat_fixture_on_gpu(Path::new("data/fixtures/torus_gt_10k.json"));
    assert!(torus_rmse < 1e-3, "torus RMSE {torus_rmse} >= 1e-3");
    assert!(torus_eik < 0.05, "torus eikonality error {torus_eik} >= 0.05");
}
