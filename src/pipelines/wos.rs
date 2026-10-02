use bytemuck::{Pod, Zeroable};

use crate::asset_loader::PatGpuAsset;
use crate::pipelines::{CameraState, SceneParams};
use crate::profiler::GpuProfiler;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
pub struct WosParamsUniform {
    pub cam_pos: [f32; 4],
    pub cam_fwd: [f32; 4],
    pub cam_right: [f32; 4],
    pub cam_up: [f32; 4],
    pub slice_origin: [f32; 4],
    pub slice_normal: [f32; 4],
    pub width: u32,
    pub height: u32,
    pub num_nodes: u32,
    pub k_neighbors: u32,
    pub lambda_scale: f32,
    pub walks_per_pixel: u32,
    pub max_walk_steps: u32,
    pub frame_index: u32,
    pub accum_count: u32,
    pub time: f32,
    pub step_index: u32,
    pub pad1: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct WosPixelState {
    hit_phi0: [f32; 4],
    walker_active: [f32; 4],
    walk_accum: [f32; 4],
    walk_val_rng: [f32; 4],
}

pub struct WosPipeline {
    init_pipeline: wgpu::ComputePipeline,
    reset_pipeline: wgpu::ComputePipeline,
    step_pipeline: wgpu::ComputePipeline,
    commit_pipeline: wgpu::ComputePipeline,
    shade_pipeline: wgpu::ComputePipeline,
    bgl: wgpu::BindGroupLayout,
    uniform_buf: wgpu::Buffer,
    states_buf: wgpu::Buffer,
    rng_buf: wgpu::Buffer,
    accum_tex: [wgpu::Texture; 2],
    accum_view: [wgpu::TextureView; 2],
    tex_size: (u32, u32),
    ping: usize,
    pub accum_count: u32,
    pub frame_index: u32,
}

impl WosPipeline {
    pub fn new(device: &wgpu::Device, width: u32, height: u32) -> Self {
        let wgsl = include_str!("../../shaders/generated/wgsl/modes__wos_pde.wgsl");
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("wos_pde_shader"),
            source: wgpu::ShaderSource::Wgsl(wgsl.into()),
        });

        let bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("wos_bgl"),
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
                    ty: wgpu::BindingType::Texture {
                        sample_type: wgpu::TextureSampleType::Float { filterable: false },
                        view_dimension: wgpu::TextureViewDimension::D2,
                        multisampled: false,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 5,
                    visibility: wgpu::ShaderStages::COMPUTE,
                    ty: wgpu::BindingType::StorageTexture {
                        access: wgpu::StorageTextureAccess::WriteOnly,
                        format: wgpu::TextureFormat::Rgba32Float,
                        view_dimension: wgpu::TextureViewDimension::D2,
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
                wgpu::BindGroupLayoutEntry {
                    binding: 7,
                    visibility: wgpu::ShaderStages::COMPUTE,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Storage { read_only: false },
                        has_dynamic_offset: false,
                        min_binding_size: None,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 8,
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

        let layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("wos_pl_layout"),
            bind_group_layouts: &[Some(&bgl)],
            immediate_size: 0,
        });
        let make_pl = |entry: &str| {
            device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
                label: Some(entry),
                layout: Some(&layout),
                module: &shader,
                entry_point: Some(entry),
                compilation_options: Default::default(),
                cache: None,
            })
        };

        let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("wos_uniform_buf"),
            size: std::mem::size_of::<WosParamsUniform>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });

        let w = width.max(1);
        let h = height.max(1);
        let (t0, v0) = Self::create_accum_tex(device, w, h, 0);
        let (t1, v1) = Self::create_accum_tex(device, w, h, 1);
        let (states_buf, rng_buf) = Self::create_state_buffers(device, w, h);

        Self {
            init_pipeline: make_pl("wos_init"),
            reset_pipeline: make_pl("wos_walk_reset"),
            step_pipeline: make_pl("wos_step"),
            commit_pipeline: make_pl("wos_walk_commit"),
            shade_pipeline: make_pl("wos_shade"),
            bgl,
            uniform_buf,
            states_buf,
            rng_buf,
            accum_tex: [t0, t1],
            accum_view: [v0, v1],
            tex_size: (w, h),
            ping: 0,
            accum_count: 0,
            frame_index: 0,
        }
    }

    fn create_state_buffers(device: &wgpu::Device, w: u32, h: u32) -> (wgpu::Buffer, wgpu::Buffer) {
        let px = (w.max(1) as u64) * (h.max(1) as u64);
        let states_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("wos_states_buf"),
            size: px * std::mem::size_of::<WosPixelState>() as u64,
            usage: wgpu::BufferUsages::STORAGE,
            mapped_at_creation: false,
        });
        let rng_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("wos_rng_buf"),
            size: px * 4,
            usage: wgpu::BufferUsages::STORAGE,
            mapped_at_creation: false,
        });
        (states_buf, rng_buf)
    }

    fn create_accum_tex(
        device: &wgpu::Device,
        w: u32,
        h: u32,
        idx: usize,
    ) -> (wgpu::Texture, wgpu::TextureView) {
        let tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some(&format!("wos_accum_tex_{idx}")),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba32Float,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::STORAGE_BINDING,
            view_formats: &[],
        });
        let view = tex.create_view(&wgpu::TextureViewDescriptor::default());
        (tex, view)
    }

    pub fn reset_accumulation(&mut self) {
        self.accum_count = 0;
    }

