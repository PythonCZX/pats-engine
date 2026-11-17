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
        cli.particles.max(32_768),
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

struct InteractiveState {
    window: Arc<Window>,
    surface: wgpu::Surface<'static>,
    device: wgpu::Device,
    queue: wgpu::Queue,
    config: wgpu::SurfaceConfiguration,
    renderer: PatRenderer,
    asset: PatGpuAsset,
    camera: CameraState,
    params: SceneParams,
    dragging: bool,
    last_cursor: Option<(f64, f64)>,
    last_time: Instant,
}

struct App {
    cli: Cli,
    state: Option<InteractiveState>,
}

impl ApplicationHandler for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.state.is_some() {
            return;
        }
        let attrs = Window::default_attributes()
            .with_title("PAT-SDF GPU Renderer (Modes: 1/2/3 | Dispersion: D | Slice: [ / ] | HUD: H)")
            .with_inner_size(PhysicalSize::new(self.cli.width, self.cli.height));
        let window = Arc::new(event_loop.create_window(attrs).expect("create window"));
        let size = window.inner_size();

        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
        let surface = instance
            .create_surface(window.clone())
            .expect("create surface");
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            force_fallback_adapter: false,
            compatible_surface: Some(&surface),
            apply_limit_buckets: false,
        }))
        .expect("find adapter");

        let features = if adapter.features().contains(wgpu::Features::TIMESTAMP_QUERY) {
            wgpu::Features::TIMESTAMP_QUERY
        } else {
            wgpu::Features::empty()
        };
        let (device, queue) = pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor {
            label: Some("pat_interactive_device"),
            required_features: features,
            required_limits: wgpu::Limits::default(),
            memory_hints: wgpu::MemoryHints::Performance,
            trace: wgpu::Trace::Off,
            experimental_features: wgpu::ExperimentalFeatures::disabled(),
        }))
        .expect("create device");

        let caps = surface.get_capabilities(&adapter);
        let format = caps
            .formats
            .iter()
            .copied()
            .find(|f| f.is_srgb())
            .unwrap_or(caps.formats[0]);
        let config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format,
            color_space: wgpu::SurfaceColorSpace::Auto,
            width: size.width.max(1),
            height: size.height.max(1),
            present_mode: wgpu::PresentMode::AutoVsync,
            alpha_mode: caps.alpha_modes[0],
            view_formats: vec![],
            desired_maximum_frame_latency: 2,
        };
        surface.configure(&device, &config);

        let asset_data = PatAssetData::from_file(&self.cli.asset).expect("load .patb");
        let asset = asset_data.upload(&device);
        let renderer = PatRenderer::new(
            &device,
            &queue,
            format,
            config.width,
            config.height,
            self.cli.particles.max(65_536),
        );

        let mut params = SceneParams::default();
        params.mode = parse_mode(&self.cli.mode);
        params.ribbon_particles = self.cli.particles;

        self.state = Some(InteractiveState {
            window,
            surface,
            device,
            queue,
            config,
            renderer,
            asset,
            camera: CameraState {
                yaw: self.cli.yaw,
                pitch: self.cli.pitch,
                distance: self.cli.distance,
                ..Default::default()
            },
            params,
            dragging: false,
            last_cursor: None,
            last_time: Instant::now(),
        });
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, _id: WindowId, event: WindowEvent) {
        let Some(st) = self.state.as_mut() else {
            return;
        };
        match event {
            WindowEvent::CloseRequested => event_loop.exit(),
            WindowEvent::Resized(sz) => {
                let w = sz.width.max(1);
                let h = sz.height.max(1);
                st.config.width = w;
                st.config.height = h;
                st.surface.configure(&st.device, &st.config);
                st.renderer.resize(&st.device, w, h);
            }
            WindowEvent::MouseInput {
                state,
                button: MouseButton::Left,
                ..
            } => {
                st.dragging = state == ElementState::Pressed;
                if !st.dragging {
                    st.last_cursor = None;
                }
            }
            WindowEvent::CursorMoved { position, .. } => {
                if st.dragging {
                    if let Some((lx, ly)) = st.last_cursor {
                        let dx = (position.x - lx) as f32;
                        let dy = (position.y - ly) as f32;
                        st.camera.yaw -= dx * 0.008;
                        st.camera.pitch = (st.camera.pitch + dy * 0.008).clamp(-1.45, 1.45);
                        st.renderer.wos.reset_accumulation();
                    }
                    st.last_cursor = Some((position.x, position.y));
                }
            }
            WindowEvent::MouseWheel { delta, .. } => {
                let dy = match delta {
                    MouseScrollDelta::LineDelta(_, y) => y * 40.0,
                    MouseScrollDelta::PixelDelta(p) => p.y as f32,
                };
                st.camera.distance = (st.camera.distance * (1.0 - dy * 0.002)).clamp(0.8, 8.0);
                st.renderer.wos.reset_accumulation();
            }
            WindowEvent::KeyboardInput { event, .. } if event.state == ElementState::Pressed => {
                match event.physical_key {
                    PhysicalKey::Code(KeyCode::Digit1) => {
                        st.params.mode = RenderMode::GrinLensing;
                        st.renderer.wos.reset_accumulation();
                    }
                    PhysicalKey::Code(KeyCode::Digit2) => {
                        st.params.mode = RenderMode::RibbonFlow;
                        st.renderer.ribbon.reset();
                    }
                    PhysicalKey::Code(KeyCode::Digit3) => {
                        st.params.mode = RenderMode::WosPde;
                        st.renderer.wos.reset_accumulation();
                    }
                    PhysicalKey::Code(KeyCode::KeyD) => {
                        st.params.dispersion_enabled = !st.params.dispersion_enabled;
                    }
                    PhysicalKey::Code(KeyCode::KeyH) => {
                        st.params.show_hud = !st.params.show_hud;
                    }
                    PhysicalKey::Code(KeyCode::BracketLeft) => {
                        st.params.wos_slice_offset = (st.params.wos_slice_offset - 0.08).clamp(-1.0, 1.0);
                        st.renderer.wos.reset_accumulation();
                    }
                    PhysicalKey::Code(KeyCode::BracketRight) => {
                        st.params.wos_slice_offset = (st.params.wos_slice_offset + 0.08).clamp(-1.0, 1.0);
                        st.renderer.wos.reset_accumulation();
                    }
                    PhysicalKey::Code(KeyCode::KeyX) => {
                        st.params.wos_slice_axis = (st.params.wos_slice_axis + 1) % 3;
                        st.renderer.wos.reset_accumulation();
                    }
                    _ => {}
                }
            }
            WindowEvent::RedrawRequested => {
                let now = Instant::now();
                let dt = (now - st.last_time).as_secs_f32().clamp(0.0, 0.1);
                st.last_time = now;
                st.params.time += dt;

                let frame = match st.surface.get_current_texture() {
                    wgpu::CurrentSurfaceTexture::Success(f)
                    | wgpu::CurrentSurfaceTexture::Suboptimal(f) => f,
                    _ => return,
                };
                let view = frame
                    .texture
                    .create_view(&wgpu::TextureViewDescriptor::default());

                st.renderer.render_frame(
                    &st.device,
                    &st.queue,
                    &st.asset,
                    &view,
                    &st.camera,
                    &st.params,
                    1,
                    false,
                );
                st.queue.present(frame);

                st.window.set_title(&format!(
                    "PAT-SDF | {} | {:.1} us | {} queries | {:.2} Mq/s",
                    st.params.mode.label(),
                    st.renderer.profiler.last_gpu_us,
                    st.renderer.profiler.last_query_count,
                    st.renderer.profiler.last_mqueries_per_sec
                ));
                st.window.request_redraw();
            }
            _ => {}
        }
    }
}

fn main() -> Result<()> {
    env_logger::init();
    let cli = Cli::parse();

    if let Some(out_path) = &cli.headless_out {
        return run_headless(&cli, out_path);
    }

    let event_loop = EventLoop::new()?;
    let mut app = App { cli, state: None };
    event_loop.run_app(&mut app)?;
    Ok(())
}
