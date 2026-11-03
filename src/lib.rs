pub mod asset_loader;
pub mod pipelines;
pub mod profiler;

#[cfg(target_arch = "wasm32")]
mod wasm_app {
    use std::cell::RefCell;
    use std::rc::Rc;

    use wasm_bindgen::prelude::*;
    use wasm_bindgen::JsCast;

    use crate::asset_loader::{PatAssetData, PatGpuAsset};
    use crate::pipelines::{CameraState, PatRenderer, RenderMode, SceneParams};

    #[wasm_bindgen]
    pub struct PatWasmEngine {
        surface: wgpu::Surface<'static>,
        device: wgpu::Device,
        queue: wgpu::Queue,
        config: wgpu::SurfaceConfiguration,
        renderer: PatRenderer,
        asset: PatGpuAsset,
        camera: CameraState,
        params: SceneParams,
        paused: bool,
    }

    #[wasm_bindgen]
    impl PatWasmEngine {
        /// Create engine instance
        pub async fn create(canvas_id: &str, patb_bytes: &[u8]) -> Result<PatWasmEngine, JsValue> {
            console_error_panic_hook::set_once();

            let window = web_sys::window().ok_or_else(|| JsValue::from_str("no window"))?;
            let document = window.document().ok_or_else(|| JsValue::from_str("no document"))?;
            let el = document
                .get_element_by_id(canvas_id)
                .ok_or_else(|| JsValue::from_str("canvas not found"))?;
            let canvas: web_sys::HtmlCanvasElement = el
                .dyn_into()
                .map_err(|_| JsValue::from_str("element is not HtmlCanvasElement"))?;

            let width = canvas.width().max(1);
            let height = canvas.height().max(1);

            let instance = wgpu::Instance::new(wgpu::InstanceDescriptor {
                backends: wgpu::Backends::BROWSER_WEBGPU,
                ..wgpu::InstanceDescriptor::new_without_display_handle()
            });
            let surface = instance
                .create_surface(wgpu::SurfaceTarget::Canvas(canvas))
                .map_err(|e| JsValue::from_str(&format!("create_surface failed: {e}")))?;

            let adapter = instance
                .request_adapter(&wgpu::RequestAdapterOptions {
                    power_preference: wgpu::PowerPreference::HighPerformance,
                    force_fallback_adapter: false,
                    compatible_surface: Some(&surface),
                    apply_limit_buckets: false,
                })
                .await
                .map_err(|e| JsValue::from_str(&format!("request_adapter failed: {e}")))?;

            let required_features = if adapter.features().contains(wgpu::Features::TIMESTAMP_QUERY) {
                wgpu::Features::TIMESTAMP_QUERY
            } else {
                wgpu::Features::empty()
            };

            let (device, queue) = adapter
                .request_device(&wgpu::DeviceDescriptor {
                    label: Some("pat_wasm_device"),
                    required_features,
                    required_limits: wgpu::Limits::downlevel_webgl2_defaults()
                        .using_resolution(adapter.limits()),
                    memory_hints: wgpu::MemoryHints::Performance,
                    trace: wgpu::Trace::Off,
                    experimental_features: wgpu::ExperimentalFeatures::disabled(),
                })
                .await
                .map_err(|e| JsValue::from_str(&format!("request_device failed: {e}")))?;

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
                width,
                height,
                present_mode: wgpu::PresentMode::AutoVsync,
                alpha_mode: caps.alpha_modes[0],
                view_formats: vec![],
                desired_maximum_frame_latency: 2,
            };
            surface.configure(&device, &config);

            let parsed = PatAssetData::from_bytes(patb_bytes)
                .map_err(|e| JsValue::from_str(&format!("invalid .patb: {e}")))?;
            let asset = parsed.upload(&device);
            let renderer = PatRenderer::new(&device, &queue, format, width, height, 262_144);

            let mut params = SceneParams::default();
            params.ribbon_particles = 65_536;

            Ok(PatWasmEngine {
                surface,
                device,
                queue,
                config,
                renderer,
                asset,
                camera: CameraState::default(),
                params,
                paused: false,
            })
        }

        pub fn load_patb(&mut self, patb_bytes: &[u8]) -> Result<(), JsValue> {
            let parsed = PatAssetData::from_bytes(patb_bytes)
                .map_err(|e| JsValue::from_str(&format!("invalid .patb: {e}")))?;
            self.asset = parsed.upload(&self.device);
            self.renderer.ribbon.reset();
            self.renderer.wos.reset_accumulation();
            Ok(())
        }

        pub fn resize(&mut self, width: u32, height: u32) {
            let w = width.max(1);
            let h = height.max(1);
            if self.config.width != w || self.config.height != h {
                self.config.width = w;
                self.config.height = h;
                self.surface.configure(&self.device, &self.config);
                self.renderer.resize(&self.device, w, h);
            }
        }

        pub fn set_mode(&mut self, mode_id: u32) {
            let new_mode = RenderMode::from_id(mode_id);
            if self.params.mode != new_mode {
                self.params.mode = new_mode;
                self.renderer.wos.reset_accumulation();
                if new_mode == RenderMode::RibbonFlow {
                    self.renderer.ribbon.reset();
                }
            }
        }

        pub fn set_dispersion(&mut self, enabled: bool) {
            self.params.dispersion_enabled = enabled;
        }

        pub fn set_slice(&mut self, axis: u32, offset: f32) {
            self.params.wos_slice_axis = axis % 3;
            self.params.wos_slice_offset = offset.clamp(-1.0, 1.0);
            self.renderer.wos.reset_accumulation();
        }

        pub fn set_ribbon_particles(&mut self, count: u32) {
            self.params.ribbon_particles = count.clamp(1024, 262_144);
        }

        pub fn set_show_hud(&mut self, show: bool) {
            self.params.show_hud = show;
        }

        pub fn set_paused(&mut self, paused: bool) {
            self.paused = paused;
        }

        pub fn orbit(&mut self, dx: f32, dy: f32) {
            self.camera.yaw -= dx * 0.008;
            self.camera.pitch = (self.camera.pitch + dy * 0.008).clamp(-1.45, 1.45);
            self.renderer.wos.reset_accumulation();
        }

        pub fn zoom(&mut self, delta: f32) {
            self.camera.distance = (self.camera.distance * (1.0 + delta * 0.001)).clamp(0.8, 8.0);
            self.renderer.wos.reset_accumulation();
        }

        pub fn render_frame(&mut self, dt_sec: f32) -> Result<(), JsValue> {
            if !self.paused {
                self.params.time += dt_sec.clamp(0.0, 0.1);
            }
            let frame = match self.surface.get_current_texture() {
                wgpu::CurrentSurfaceTexture::Success(f)
                | wgpu::CurrentSurfaceTexture::Suboptimal(f) => f,
                _ => return Ok(()),
            };
            let view = frame
                .texture
                .create_view(&wgpu::TextureViewDescriptor::default());

            self.renderer.render_frame(
                &self.device,
                &self.queue,
                &self.asset,
                &view,
                &self.camera,
                &self.params,
                1,
                false,
            );
            self.queue.present(frame);
            Ok(())
        }

        pub fn gpu_us(&self) -> f64 {
            self.renderer.profiler.last_gpu_us
        }

        pub fn query_count(&self) -> f64 {
            self.renderer.profiler.last_query_count as f64
        }

        pub fn mqueries_per_sec(&self) -> f64 {
            self.renderer.profiler.last_mqueries_per_sec
        }

        pub fn timestamp_supported(&self) -> bool {
            self.renderer.profiler.supports_timestamps()
        }

        pub fn accum_frames(&self) -> u32 {
            self.renderer.wos.accum_count
        }
    }

    // Keep Rc/RefCell unused import clean if needed later
    fn _keep(_: Rc<RefCell<u8>>) {}
}
