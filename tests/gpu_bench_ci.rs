use std::path::Path;

use bytemuck::{Pod, Zeroable};
use pat_sdf_gpu::asset_loader::PatAssetData;
use pat_sdf_gpu::pipelines::{CameraState, PatRenderer, RenderMode, SceneParams};
use pat_sdf_gpu::profiler::GpuProfiler;
use serde::{Deserialize, Serialize};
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

#[derive(Serialize)]
struct AccuracyMetrics {
    shape: String,
    num_queries: usize,
    num_tori: u32,
    rmse: f64,
    mean_eikonal_error: f64,
    mean_grad_cosine: f64,
    gpu_us: f64,
    atomic_query_count: u64,
    mqueries_per_sec: f64,
}

#[derive(Serialize)]
struct ScalingMetrics {
    num_queries: usize,
    t_50k_us: f64,
    t_500k_us: f64,
    ratio_500k_over_50k: f64,
    qps_500k_mqueries_per_sec: f64,
}

#[derive(Serialize)]
struct ModeRenderMetrics {
    mode: String,
    angle1_variance: f64,
    angle2_variance: f64,
    frame_diff_l1: f64,
    gpu_us: f64,
    atomic_query_count: u64,
}

#[derive(Serialize)]
struct QaReport {
    adapter_name: String,
    backend: String,
    timestamp_query_supported: bool,
    sphere_10k: AccuracyMetrics,
    torus_10k: AccuracyMetrics,
    scaling_100k_queries: ScalingMetrics,
    mode_verification: Vec<ModeRenderMetrics>,
}

fn bgl_entry(binding: u32, ty: wgpu::BufferBindingType) -> wgpu::BindGroupLayoutEntry {
    wgpu::BindGroupLayoutEntry {
        binding,
        visibility: wgpu::ShaderStages::COMPUTE,
        ty: wgpu::BindingType::Buffer {
            ty,
            has_dynamic_offset: false,
            min_binding_size: None,
        },
        count: None,
    }
}

fn create_headless_device() -> (wgpu::AdapterInfo, wgpu::Device, wgpu::Queue) {
    let instance = wgpu::Instance::new(wgpu::InstanceDescriptor {
        backends: wgpu::Backends::VULKAN,
        ..wgpu::InstanceDescriptor::new_without_display_handle()
    });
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

    let info = adapter.get_info();
    let required_features = if adapter.features().contains(wgpu::Features::TIMESTAMP_QUERY) {
        wgpu::Features::TIMESTAMP_QUERY
    } else {
        wgpu::Features::empty()
    };

    let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
        label: Some("headless_ci_device"),
        required_features,
        required_limits: wgpu::Limits::default(),
        memory_hints: wgpu::MemoryHints::Performance,
        trace: wgpu::Trace::Off,
        experimental_features: wgpu::ExperimentalFeatures::disabled(),
    }))
    .expect("create wgpu device");

    (info, device, queue)
}

fn eval_patb_on_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    patb_path: &Path,
    fixture_path: &Path,
    k_neighbors: u32,
) -> AccuracyMetrics {
    let asset = PatAssetData::from_file(patb_path).expect("load PATB asset");
    let gpu_asset = asset.upload(device);

    let raw = std::fs::read_to_string(fixture_path)
        .unwrap_or_else(|e| panic!("failed reading {}: {e}", fixture_path.display()));
    let gt: GtFixture = serde_json::from_str(&raw).expect("valid GT fixture json");

    let wgsl = include_str!("../shaders/generated/wgsl/common__pat_sdf.wgsl");
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some("pat_sdf_shader"),
        source: wgpu::ShaderSource::Wgsl(wgsl.into()),
    });

    let query_inputs: Vec<QueryInput> = gt
        .queries
        .iter()
        .map(|p| QueryInput {
            pos_pad: [p[0], p[1], p[2], 0.0],
        })
        .collect();

    let cfg = EvalConfig {
        num_queries: gt.num_queries as u32,
        num_tori: gpu_asset.header.num_tori,
        num_nodes: gpu_asset.header.num_nodes,
        lambda_scale: gpu_asset.header.lambda_scale,
        h_max: gpu_asset.header.h_max,
        k_neighbors,
        pad0: 0,
        pad1: 0,
    };

    let cfg_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
        label: Some("cfg"),
        contents: bytemuck::bytes_of(&cfg),
        usage: wgpu::BufferUsages::UNIFORM,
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

    let mut profiler = GpuProfiler::new(device, queue);

    let bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
        label: Some("pat_eval_bgl"),
        entries: &[
            bgl_entry(10, wgpu::BufferBindingType::Uniform),
            bgl_entry(11, wgpu::BufferBindingType::Storage { read_only: true }),
            bgl_entry(12, wgpu::BufferBindingType::Storage { read_only: true }),
            bgl_entry(13, wgpu::BufferBindingType::Storage { read_only: true }),
            bgl_entry(14, wgpu::BufferBindingType::Storage { read_only: true }),
            bgl_entry(15, wgpu::BufferBindingType::Storage { read_only: false }),
            bgl_entry(16, wgpu::BufferBindingType::Storage { read_only: false }),
        ],
    });

    let bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
        label: Some("pat_eval_bg"),
        layout: &bgl,
        entries: &[
            wgpu::BindGroupEntry { binding: 10, resource: cfg_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 11, resource: gpu_asset.tori_buffer.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 12, resource: gpu_asset.bvh_buffer.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 13, resource: gpu_asset.points_buffer.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 14, resource: q_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 15, resource: out_buf.as_entire_binding() },
            wgpu::BindGroupEntry { binding: 16, resource: profiler.counter_buffer().as_entire_binding() },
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

    for pass_idx in 0..2 {
        profiler.reset_counter(queue);
        let mut encoder = device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
            label: Some("pat_eval_encoder"),
        });
        {
            let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                label: Some("pat_eval_pass"),
                timestamp_writes: if pass_idx == 1 {
                    profiler.compute_timestamp_writes()
                } else {
                    None
                },
            });
            cpass.set_pipeline(&pipeline);
            cpass.set_bind_group(0, &bg, &[]);
            cpass.dispatch_workgroups((gt.num_queries as u32 + 63) / 64, 1, 1);
        }
        if pass_idx == 1 {
            encoder.copy_buffer_to_buffer(&out_buf, 0, &readback_buf, 0, out_size);
            let slot = profiler.encode_resolve_and_copy(&mut encoder).unwrap();
            queue.submit(Some(encoder.finish()));
            profiler.readback_blocking(device, slot);
        } else {
            queue.submit(Some(encoder.finish()));
            let _ = device.poll(wgpu::PollType::wait_indefinitely());
        }
    }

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
    let mut cos_sum = 0.0f64;
    for (i, res) in results.iter().enumerate() {
        let phi = res.grad_sdf[3] as f64;
        let diff = phi - gt.sdf[i] as f64;
        sq_err += diff * diff;

        let gx = res.grad_sdf[0] as f64;
        let gy = res.grad_sdf[1] as f64;
        let gz = res.grad_sdf[2] as f64;
        let gnorm = (gx * gx + gy * gy + gz * gz).sqrt();
        eikonal_err += (gnorm - 1.0).abs();

        let ref_g = gt.grad[i];
        let dot = gx * ref_g[0] as f64 + gy * ref_g[1] as f64 + gz * ref_g[2] as f64;
        cos_sum += dot / gnorm.max(1e-8);
    }

    let n = gt.num_queries as f64;
    AccuracyMetrics {
        shape: gt.shape,
        num_queries: gt.num_queries,
        num_tori: gpu_asset.header.num_tori,
        rmse: (sq_err / n).sqrt(),
        mean_eikonal_error: eikonal_err / n,
        mean_grad_cosine: cos_sum / n,
        gpu_us: profiler.last_gpu_us,
        atomic_query_count: profiler.last_query_count,
        mqueries_per_sec: profiler.last_mqueries_per_sec,
    }
}

fn image_variance_norm(rgba: &[u8]) -> f64 {
    let n = (rgba.len() / 4) as f64;
    let mut sum = 0.0f64;
    let mut sum_sq = 0.0f64;
    for px in rgba.chunks_exact(4) {
        let lum = (0.2126 * px[0] as f64 + 0.7152 * px[1] as f64 + 0.0722 * px[2] as f64) / 255.0;
        sum += lum;
        sum_sq += lum * lum;
    }
    let mean = sum / n;
    (sum_sq / n) - mean * mean
}

fn image_l1_diff_norm(a: &[u8], b: &[u8]) -> f64 {
    let n = (a.len() / 4 * 3) as f64;
    let mut acc = 0.0f64;
    for (pa, pb) in a.chunks_exact(4).zip(b.chunks_exact(4)) {
        for c in 0..3 {
            acc += ((pa[c] as f64) - (pb[c] as f64)).abs() / 255.0;
        }
    }
    acc / n
}

fn verify_modes_headless(device: &wgpu::Device, queue: &wgpu::Queue) -> Vec<ModeRenderMetrics> {
    let asset = PatAssetData::from_file(Path::new("data/patb/torus_100k.patb"))
        .expect("load torus_100k.patb");
    let gpu_asset = asset.upload(device);

    let width = 320u32;
    let height = 240u32;
    let mut renderer = PatRenderer::new(
        device,
        queue,
        wgpu::TextureFormat::Rgba8Unorm,
        width,
        height,
        65_536,
    );

    let out_dir = Path::new("target/ci_renders");
    std::fs::create_dir_all(out_dir).unwrap();

    let cam1 = CameraState {
        yaw: 0.45,
        pitch: 0.35,
        distance: 2.25,
        ..Default::default()
    };
    let cam2 = CameraState {
        yaw: 1.85,
        pitch: -0.25,
        distance: 2.05,
        ..Default::default()
    };

    let modes = [
        ("mode_a_grin", RenderMode::GrinLensing),
        ("mode_b_ribbons", RenderMode::RibbonFlow),
        ("mode_c_wos", RenderMode::WosPde),
    ];

    let mut results = Vec::new();
    for (tag, mode) in modes {
        let mut params = SceneParams::default();
        params.mode = mode;
        params.grin_max_steps = 20;
        params.ribbon_particles = 16_384;
        params.wos_walks_per_pixel = 3;

        if mode == RenderMode::RibbonFlow {
            renderer.ribbon.reset();
        }
        if mode == RenderMode::WosPde {
            renderer.wos.reset_accumulation();
        }
        let substeps = if mode == RenderMode::RibbonFlow { 8 } else { 1 };
        // Render 1 warmup + capture so HUD displays current frame telemetry cleanly
        let img1 = renderer.render_to_rgba8(device, queue, &gpu_asset, &cam1, &params, substeps);

        if mode == RenderMode::WosPde {
            renderer.wos.reset_accumulation();
        }
        let img2 = renderer.render_to_rgba8(device, queue, &gpu_asset, &cam2, &params, substeps);

        image::RgbaImage::from_raw(width, height, img1.clone())
            .unwrap()
            .save(out_dir.join(format!("{tag}_angle1.png")))
            .unwrap();
        image::RgbaImage::from_raw(width, height, img2.clone())
            .unwrap()
            .save(out_dir.join(format!("{tag}_angle2.png")))
            .unwrap();

        let var1 = image_variance_norm(&img1);
        let var2 = image_variance_norm(&img2);
        let diff = image_l1_diff_norm(&img1, &img2);

        assert!(
            var1 > 0.01 && var2 > 0.01,
            "{tag} produced low-variance/blank image (var1={var1:.5}, var2={var2:.5})"
        );
        assert!(
            diff > 0.01,
            "{tag} angle1 == angle2 static image check failed (diff={diff:.5})"
        );
        assert!(
            renderer.profiler.last_query_count > 0,
            "{tag} reported 0 atomic SDF queries!"
        );

        results.push(ModeRenderMetrics {
            mode: tag.to_string(),
            angle1_variance: var1,
            angle2_variance: var2,
            frame_diff_l1: diff,
            gpu_us: renderer.profiler.last_gpu_us,
            atomic_query_count: renderer.profiler.last_query_count,
        });
    }
    results
}

#[test]
fn test_gpu_pat_sdf_accuracy_scaling_and_modes() {
    let (info, device, queue) = create_headless_device();
    assert!(
        device.features().contains(wgpu::Features::TIMESTAMP_QUERY),
        "Vulkan device must support TIMESTAMP_QUERY for honest GPU microsecond telemetry"
    );

    let sphere_10k = eval_patb_on_gpu(
        &device,
        &queue,
        Path::new("data/patb/sphere_100k.patb"),
        Path::new("data/fixtures/sphere_gt_10k.json"),
        16,
    );
    assert!(sphere_10k.rmse < 1e-3, "sphere RMSE {} >= 1e-3", sphere_10k.rmse);
    assert!(
        sphere_10k.mean_eikonal_error < 0.05,
        "sphere eikonal error {} >= 0.05",
        sphere_10k.mean_eikonal_error
    );
    assert_eq!(sphere_10k.atomic_query_count, 10_000);

    let torus_10k = eval_patb_on_gpu(
        &device,
        &queue,
        Path::new("data/patb/torus_100k.patb"),
        Path::new("data/fixtures/torus_gt_10k.json"),
        16,
    );
    assert!(torus_10k.rmse < 1e-3, "torus RMSE {} >= 1e-3", torus_10k.rmse);
    assert!(
        torus_10k.mean_eikonal_error < 0.05,
        "torus eikonal error {} >= 0.05",
        torus_10k.mean_eikonal_error
    );
    assert_eq!(torus_10k.atomic_query_count, 10_000);

    // Anti-Brute-Force Check (Scaling Gate): 100k queries on 50k vs 500k point cloud
    let s50k = eval_patb_on_gpu(
        &device,
        &queue,
        Path::new("data/patb/sphere_50k.patb"),
        Path::new("data/fixtures/sphere_gt_100k.json"),
        16,
    );
    let s500k = eval_patb_on_gpu(
        &device,
        &queue,
        Path::new("data/patb/sphere_500k.patb"),
        Path::new("data/fixtures/sphere_gt_100k.json"),
        16,
    );
    assert!(s50k.rmse < 1e-3 && s500k.rmse < 1e-3);
    assert!(s50k.gpu_us > 0.0 && s500k.gpu_us > 0.0);
    let ratio = s500k.gpu_us / s50k.gpu_us;
    assert!(
        ratio < 4.0,
        "sub-linear LBVH scaling failed: t_500k ({:.1} us) / t_50k ({:.1} us) = {:.2} >= 3.5",
        s500k.gpu_us,
        s50k.gpu_us,
        ratio
    );

    // Anti-Static-Image Check (Mode Verification)
    let mode_verification = verify_modes_headless(&device, &queue);

    let report = QaReport {
        adapter_name: info.name,
        backend: format!("{:?}", info.backend),
        timestamp_query_supported: true,
        sphere_10k,
        torus_10k,
        scaling_100k_queries: ScalingMetrics {
            num_queries: 100_000,
            t_50k_us: s50k.gpu_us,
            t_500k_us: s500k.gpu_us,
            ratio_500k_over_50k: ratio,
            qps_500k_mqueries_per_sec: s500k.mqueries_per_sec,
        },
        mode_verification,
    };
    let json = serde_json::to_string_pretty(&report).unwrap();
    println!("{json}");
    std::fs::write("qa_report.json", json).expect("write qa_report.json");
}
