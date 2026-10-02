pub mod composite;
pub mod grin;
pub mod ribbon;
pub mod wos;

use glam::{Mat4, Vec3};

use crate::asset_loader::PatGpuAsset;
use crate::pipelines::composite::{CompositeParamsUniform, CompositePipeline};
use crate::pipelines::grin::GrinPipeline;
use crate::pipelines::ribbon::RibbonPipeline;
use crate::pipelines::wos::WosPipeline;
use crate::profiler::GpuProfiler;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RenderMode {
    GrinLensing = 0,
    RibbonFlow = 1,
    WosPde = 2,
}

impl RenderMode {
    pub fn from_id(id: u32) -> Self {
        match id {
            0 => Self::GrinLensing,
            1 => Self::RibbonFlow,
            _ => Self::WosPde,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::GrinLensing => "Mode A: GRIN Optical Lensing",
            Self::RibbonFlow => "Mode B: Curvature-Flow Silk Ribbons",
            Self::WosPde => "Mode C: Walk-on-Spheres PDE",
        }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct CameraState {
    pub yaw: f32,
    pub pitch: f32,
    pub distance: f32,
    pub target: Vec3,
    pub fov_y_rad: f32,
}

impl Default for CameraState {
    fn default() -> Self {
        Self {
            yaw: 0.55,
            pitch: 0.32,
            distance: 2.35,
            target: Vec3::ZERO,
            fov_y_rad: 45.0f32.to_radians(),
        }
    }
}

impl CameraState {
    pub fn eye_pos(&self) -> Vec3 {
        let cp = self.pitch.cos();
        let sp = self.pitch.sin();
        let cy = self.yaw.cos();
        let sy = self.yaw.sin();
        self.target + Vec3::new(cp * sy, sp, cp * cy) * self.distance
    }

    pub fn basis_vectors(&self, aspect: f32) -> (Vec3, Vec3, Vec3, Vec3) {
        let eye = self.eye_pos();
        let fwd = (self.target - eye).normalize_or_zero();
        let right_dir = fwd.cross(Vec3::Y).normalize_or_zero();
        let up_dir = right_dir.cross(fwd).normalize_or_zero();
        let half_h = (self.fov_y_rad * 0.5).tan();
        let half_w = half_h * aspect;
        (eye, fwd, right_dir * half_w, up_dir * half_h)
    }

    pub fn view_proj(&self, aspect: f32) -> Mat4 {
        let eye = self.eye_pos();
        let view = Mat4::look_at_rh(eye, self.target, Vec3::Y);
        let proj = Mat4::perspective_rh(self.fov_y_rad, aspect.max(0.1), 0.05, 50.0);
        proj * view
    }
}

#[derive(Clone, Copy, Debug)]
pub struct SceneParams {
    pub mode: RenderMode,
    pub k_neighbors: u32,
    pub time: f32,
    pub show_hud: bool,
    // Mode A
    pub dispersion_enabled: bool,
    pub grin_alpha: f32,
    pub grin_beta: f32,
    pub grin_tau: f32,
    pub grin_step_size: f32,
    pub grin_max_steps: u32,
    // Mode B
    pub ribbon_particles: u32,
    pub ribbon_width: f32,
    pub ribbon_dt: f32,
    pub ribbon_curl_gamma: f32,
    pub ribbon_noise_freq: f32,
    pub ribbon_max_age: f32,
    // Mode C
    pub wos_slice_axis: u32,
    pub wos_slice_offset: f32,
    pub wos_walks_per_pixel: u32,
    pub wos_eps: f32,
}

impl Default for SceneParams {
    fn default() -> Self {
        Self {
            mode: RenderMode::GrinLensing,
            k_neighbors: 16,
            time: 0.0,
            show_hud: true,
            dispersion_enabled: true,
            grin_alpha: 0.55,
            grin_beta: 5.5,
            grin_tau: 0.16,
            grin_step_size: 0.035,
            grin_max_steps: 24,
            ribbon_particles: 32_768,
            ribbon_width: 0.009,
            ribbon_dt: 0.016,
            ribbon_curl_gamma: 0.85,
            ribbon_noise_freq: 3.2,
            ribbon_max_age: 3.2,
            wos_slice_axis: 0,
            wos_slice_offset: 0.0,
            wos_walks_per_pixel: 4,
            wos_eps: 0.014,
        }
    }
}

pub struct PatRenderer {
    pub grin: GrinPipeline,
    pub ribbon: RibbonPipeline,
    pub wos: WosPipeline,
    pub composite: CompositePipeline,
    pub profiler: GpuProfiler,
    hdr32_tex: wgpu::Texture,
    hdr32_view: wgpu::TextureView,
    hdr16_tex: wgpu::Texture,
    hdr16_view: wgpu::TextureView,
    size: (u32, u32),
}

impl PatRenderer {
    pub fn new(
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        target_format: wgpu::TextureFormat,
        width: u32,
        height: u32,
        max_particles: u32,
    ) -> Self {
        let w = width.max(1);
        let h = height.max(1);
        let (hdr32_tex, hdr32_view) = Self::create_hdr32(device, w, h);
        let (hdr16_tex, hdr16_view) = Self::create_hdr16(device, w, h);
        Self {
            grin: GrinPipeline::new(device),
            ribbon: RibbonPipeline::new(device, max_particles, w, h),
            wos: WosPipeline::new(device, w, h),
            composite: CompositePipeline::new(device, target_format),
            profiler: GpuProfiler::new(device, queue),
            hdr32_tex,
            hdr32_view,
            hdr16_tex,
            hdr16_view,
            size: (w, h),
        }
    }

    fn create_hdr32(device: &wgpu::Device, w: u32, h: u32) -> (wgpu::Texture, wgpu::TextureView) {
        let tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("pat_hdr32_tex"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba32Float,
            usage: wgpu::TextureUsages::STORAGE_BINDING | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        let view = tex.create_view(&wgpu::TextureViewDescriptor::default());
        (tex, view)
    }

    fn create_hdr16(device: &wgpu::Device, w: u32, h: u32) -> (wgpu::Texture, wgpu::TextureView) {
        let tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("pat_hdr16_tex"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba16Float,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
            view_formats: &[],
        });
        let view = tex.create_view(&wgpu::TextureViewDescriptor::default());
        (tex, view)
    }

    pub fn resize(&mut self, device: &wgpu::Device, width: u32, height: u32) {
        let w = width.max(1);
        let h = height.max(1);
        if self.size != (w, h) {
            let (t32, v32) = Self::create_hdr32(device, w, h);
            let (t16, v16) = Self::create_hdr16(device, w, h);
            self.hdr32_tex = t32;
            self.hdr32_view = v32;
            self.hdr16_tex = t16;
            self.hdr16_view = v16;
            self.size = (w, h);
            self.wos.reset_accumulation();
        }
    }

    pub fn render_frame(
        &mut self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        asset: &PatGpuAsset,
        target_view: &wgpu::TextureView,
        camera: &CameraState,
        params: &SceneParams,
        ribbon_substeps: u32,
        blocking_telemetry: bool,
    ) {
        let (w, h) = self.size;
        self.profiler.reset_counter(queue);
        let mut encoder = device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
            label: Some("pat_frame_encoder"),
        });

        let (hdr_view, accum_frames): (&wgpu::TextureView, u32) = match params.mode {
            RenderMode::GrinLensing => {
                self.grin.encode(
                    device,
                    queue,
                    &mut encoder,
                    asset,
                    &self.profiler,
                    &self.hdr32_view,
                    camera,
                    params,
                    w,
                    h,
                );
                (&self.hdr32_view, 0)
            }
            RenderMode::RibbonFlow => {
                self.ribbon.encode(
                    device,
                    queue,
                    &mut encoder,
                    asset,
                    &self.profiler,
                    &self.hdr16_view,
                    camera,
                    params,
                    w,
                    h,
                    ribbon_substeps,
                );
                (&self.hdr16_view, 0)
            }
            RenderMode::WosPde => {
                let count = self.wos.accum_count.saturating_add(1);
                let view = self.wos.encode(
                    device,
                    queue,
                    &mut encoder,
                    asset,
                    &self.profiler,
                    camera,
                    params,
                    w,
                    h,
                );
                (view, count)
            }
        };

        let comp_params = CompositeParamsUniform {
            width: w,
            height: h,
            mode_id: params.mode as u32,
            gpu_us_int: self.profiler.last_gpu_us.round() as u32,
            query_count: self.profiler.last_query_count.min(u32::MAX as u64) as u32,
            mqueries_x100: (self.profiler.last_mqueries_per_sec * 100.0).round() as u32,
            accum_frames,
            flags: if params.show_hud { 1 } else { 0 },
        };
        self.composite
            .encode(device, queue, &mut encoder, hdr_view, target_view, comp_params);

        let maybe_slot = self.profiler.encode_resolve_and_copy(&mut encoder);
        queue.submit(Some(encoder.finish()));

        if blocking_telemetry {
            #[cfg(not(target_arch = "wasm32"))]
            if let Some(slot) = maybe_slot {
                self.profiler.readback_blocking(device, slot);
            }
            #[cfg(target_arch = "wasm32")]
            self.profiler.poll_nonblocking(device, maybe_slot);
        } else {
            self.profiler.poll_nonblocking(device, maybe_slot);
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    pub fn render_to_rgba8(
        &mut self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        asset: &PatGpuAsset,
        camera: &CameraState,
        params: &SceneParams,
        ribbon_substeps: u32,
    ) -> Vec<u8> {
        let (w, h) = self.size;
        let tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("headless_rgba_target"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: self.composite.target_format,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });
        let view = tex.create_view(&wgpu::TextureViewDescriptor::default());

        self.render_frame(
            device,
            queue,
            asset,
            &view,
            camera,
            params,
            ribbon_substeps,
            true,
        );

        let bpr = ((w * 4 + 255) / 256) * 256;
        let readback_size = (bpr * h) as u64;
        let readback_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("headless_png_readback"),
            size: readback_size,
            usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });

        let mut encoder = device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
            label: Some("copy_rgba_encoder"),
        });
        encoder.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo {
                texture: &tex,
                mip_level: 0,
                origin: wgpu::Origin3d::ZERO,
                aspect: wgpu::TextureAspect::All,
            },
            wgpu::TexelCopyBufferInfo {
                buffer: &readback_buf,
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(bpr),
                    rows_per_image: Some(h),
                },
            },
            wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
        );
        queue.submit(Some(encoder.finish()));

        let slice = readback_buf.slice(..);
        let (tx, rx) = std::sync::mpsc::channel();
        slice.map_async(wgpu::MapMode::Read, move |r| {
            let _ = tx.send(r);
        });
        let _ = device.poll(wgpu::PollType::wait_indefinitely());
        let _ = rx.recv();

        let view_data = slice.get_mapped_range().expect("map rgba readback");
        let mut pixels = Vec::with_capacity((w * h * 4) as usize);
        for row in 0..h as usize {
            let start = row * bpr as usize;
            pixels.extend_from_slice(&view_data[start..start + (w * 4) as usize]);
        }
        pixels
    }
}
