use std::path::PathBuf;
use std::sync::Arc;
use std::time::Instant;

use anyhow::{Context, Result};
use clap::Parser;
use pat_sdf_gpu::asset_loader::{PatAssetData, PatGpuAsset};
use pat_sdf_gpu::pipelines::{CameraState, PatRenderer, RenderMode, SceneParams};
use winit::application::ApplicationHandler;
use winit::dpi::PhysicalSize;
use winit::event::{ElementState, MouseButton, MouseScrollDelta, WindowEvent};
use winit::event_loop::{ActiveEventLoop, EventLoop};
use winit::keyboard::{KeyCode, PhysicalKey};
use winit::window::{Window, WindowId};

#[derive(Parser, Debug)]
#[command(name = "pat-sdf-gpu", about = "GPU Points as Tori (PAT) SDF Engine")]
struct Cli {
    /// Path to .patb primitive + LBVH asset
    #[arg(long, default_value = "data/patb/torus_100k.patb")]
    asset: PathBuf,

    /// Visual mode: a (GRIN lensing), b (silk ribbons), c (Walk-on-Spheres PDE)
    #[arg(long, default_value = "a")]
    mode: String,

    /// Render a single headless frame to PNG and exit
    #[arg(long)]
    headless_out: Option<PathBuf>,

    #[arg(long, default_value_t = 960)]
    width: u32,

    #[arg(long, default_value_t = 640)]
    height: u32,

    #[arg(long, default_value_t = 0.55, allow_hyphen_values = true)]
    yaw: f32,

    #[arg(long, default_value_t = 0.32, allow_hyphen_values = true)]
    pitch: f32,

    #[arg(long, default_value_t = 2.35)]
    distance: f32,

    #[arg(long, default_value_t = 65536)]
    particles: u32,

    #[arg(long, default_value_t = 0.009)]
    ribbon_width: f32,

    #[arg(long, default_value_t = 0.0, allow_hyphen_values = true)]
    target_x: f32,

    #[arg(long, default_value_t = 0.0, allow_hyphen_values = true)]
    target_y: f32,

    #[arg(long, default_value_t = 0.0, allow_hyphen_values = true)]
    target_z: f32,

    #[arg(long, default_value_t = false)]
    no_hud: bool,

    #[arg(long, default_value_t = 4)]
    wos_frames: u32,

    #[arg(long, default_value_t = 0)]
    slice_axis: u32,

    #[arg(long, default_value_t = 0.0, allow_hyphen_values = true)]
    slice_offset: f32,

    #[arg(long, default_value_t = 16)]
    k_neighbors: u32,
}

fn parse_mode(s: &str) -> RenderMode {
    match s.to_ascii_lowercase().as_str() {
        "b" | "1" | "ribbon" | "ribbons" => RenderMode::RibbonFlow,
        "c" | "2" | "wos" | "pde" => RenderMode::WosPde,
        _ => RenderMode::GrinLensing,
    }
}

fn run_headless(cli: &Cli, out_path: &PathBuf) -> Result<()> {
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
    .context("no wgpu adapter available")?;

    let features = if adapter.features().contains(wgpu::Features::TIMESTAMP_QUERY) {
        wgpu::Features::TIMESTAMP_QUERY
    } else {
        wgpu::Features::empty()
    };

    let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
        label: Some("pat_headless_device"),
        required_features: features,
        required_limits: wgpu::Limits::default(),
        memory_hints: wgpu::MemoryHints::Performance,
        trace: wgpu::Trace::Off,
        experimental_features: wgpu::ExperimentalFeatures::disabled(),
    }))?;

    let asset_data = PatAssetData::from_file(&cli.asset)?;
    let gpu_asset = asset_data.upload(&device);

    let mut renderer = PatRenderer::new(
        &device,
        &queue,
        wgpu::TextureFormat::Rgba8Unorm,
        cli.width,
        cli.height,
        cli.particles.max(65_536),
    );
    let camera = CameraState {
        yaw: cli.yaw,
        pitch: cli.pitch,
        distance: cli.distance,
        target: glam::Vec3::new(cli.target_x, cli.target_y, cli.target_z),
        ..Default::default()
    };
    let mut params = SceneParams::default();
    params.mode = parse_mode(&cli.mode);
    params.ribbon_particles = cli.particles;
    params.ribbon_width = cli.ribbon_width;
    params.show_hud = !cli.no_hud;
    params.wos_slice_axis = cli.slice_axis;
    params.wos_slice_offset = cli.slice_offset;
    params.k_neighbors = cli.k_neighbors;

    let substeps = if params.mode == RenderMode::RibbonFlow {
        10
    } else {
        1
    };
    if params.mode == RenderMode::WosPde {
        let frames = cli.wos_frames.max(1);
        for _ in 0..(frames - 1) {
            let _ = renderer.render_to_rgba8(&device, &queue, &gpu_asset, &camera, &params, 1);
        }
    }
    let rgba = renderer.render_to_rgba8(&device, &queue, &gpu_asset, &camera, &params, substeps);

    let img = image::RgbaImage::from_raw(cli.width, cli.height, rgba)
        .context("construct RgbaImage from GPU readback")?;
    if let Some(parent) = out_path.parent() {
        if !parent.as_os_str().is_empty() {
            std::fs::create_dir_all(parent)?;
        }
    }
    img.save(out_path)?;
    println!(
        "Saved {} ({}x{}, {}, gpu_us={:.1} us, queries={}, {:.2} Mq/s)",
        out_path.display(),
        cli.width,
        cli.height,
        params.mode.label(),
        renderer.profiler.last_gpu_us,
        renderer.profiler.last_query_count,
        renderer.profiler.last_mqueries_per_sec
    );
    Ok(())
}

