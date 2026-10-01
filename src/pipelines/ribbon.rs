use bytemuck::{Pod, Zeroable};

use crate::asset_loader::PatGpuAsset;
use crate::pipelines::{CameraState, SceneParams};
use crate::profiler::GpuProfiler;

pub const MAX_RIBBON_PARTICLES: u32 = 1_000_000;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
pub struct RibbonParamsUniform {
    pub view_proj: [[f32; 4]; 4],
    pub cam_pos: [f32; 4],
    pub guide_vec: [f32; 4],
    pub num_particles: u32,
    pub num_tori: u32,
    pub num_nodes: u32,
    pub k_neighbors: u32,
    pub lambda_scale: f32,
    pub dt: f32,
    pub time: f32,
    pub ribbon_width: f32,
    pub noise_freq: f32,
    pub max_age: f32,
    pub frame_index: u32,
    pub pad0: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct ParticleState {
    pos_age: [f32; 4],
    vel_speed: [f32; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct ParticleTrail {
    pts: [[f32; 4]; 8],
}

const MAX_SUBSTEPS: usize = 16;

pub struct RibbonPipeline {
    advect_pipeline: wgpu::ComputePipeline,
    render_pipeline: wgpu::RenderPipeline,
    advect_bgl: wgpu::BindGroupLayout,
    render_uniform_bgl: wgpu::BindGroupLayout,
    render_storage_bgl: wgpu::BindGroupLayout,
    substep_uniform_bufs: Vec<wgpu::Buffer>,
    states_buf: wgpu::Buffer,
    trails_buf: wgpu::Buffer,
    depth_tex: wgpu::Texture,
    depth_view: wgpu::TextureView,
    depth_size: (u32, u32),
    capacity: u32,
    pub frame_index: u32,
}

impl RibbonPipeline {
    pub fn new(device: &wgpu::Device, max_particles: u32, width: u32, height: u32) -> Self {
        let cap = max_particles.clamp(1024, MAX_RIBBON_PARTICLES);
        let wgsl = include_str!("../../shaders/generated/wgsl/modes__ribbon_flow.wgsl");
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("ribbon_flow_shader"),
            source: wgpu::ShaderSource::Wgsl(wgsl.into()),
        });

        let advect_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("ribbon_advect_bgl"),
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
                        ty: wgpu::BufferBindingType::Storage { read_only: false },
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

        let advect_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("ribbon_advect_pl_layout"),
            bind_group_layouts: &[Some(&advect_bgl)],
            immediate_size: 0,
        });
        let advect_pipeline = device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: Some("ribbon_advect_pipeline"),
            layout: Some(&advect_layout),
            module: &shader,
            entry_point: Some("advect_ribbons"),
            compilation_options: Default::default(),
            cache: None,
        });

        let render_uniform_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("ribbon_render_uniform_bgl"),
            entries: &[wgpu::BindGroupLayoutEntry {
                binding: 0,
                visibility: wgpu::ShaderStages::VERTEX_FRAGMENT,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Uniform,
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            }],
        });

        let render_storage_bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("ribbon_render_storage_bgl"),
            entries: &[
                wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::VERTEX,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Storage { read_only: true },
                        has_dynamic_offset: false,
                        min_binding_size: None,
                    },
                    count: None,
                },
                wgpu::BindGroupLayoutEntry {
                    binding: 1,
                    visibility: wgpu::ShaderStages::VERTEX,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Storage { read_only: true },
                        has_dynamic_offset: false,
                        min_binding_size: None,
                    },
                    count: None,
                },
            ],
        });

        let render_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("ribbon_render_pl_layout"),
            bind_group_layouts: &[Some(&render_uniform_bgl), Some(&render_storage_bgl)],
            immediate_size: 0,
        });

        let render_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("ribbon_render_pipeline"),
            layout: Some(&render_layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs_ribbon"),
                compilation_options: Default::default(),
                buffers: &[],
            },
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs_ribbon"),
                compilation_options: Default::default(),
                targets: &[Some(wgpu::ColorTargetState {
                    format: wgpu::TextureFormat::Rgba16Float,
                    blend: Some(wgpu::BlendState::PREMULTIPLIED_ALPHA_BLENDING),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::TriangleStrip,
                strip_index_format: None,
                front_face: wgpu::FrontFace::Ccw,
                cull_mode: None,
                unclipped_depth: false,
                polygon_mode: wgpu::PolygonMode::Fill,
                conservative: false,
            },
            depth_stencil: Some(wgpu::DepthStencilState {
                format: wgpu::TextureFormat::Depth32Float,
                depth_write_enabled: Some(true),
                depth_compare: Some(wgpu::CompareFunction::LessEqual),
                stencil: Default::default(),
                bias: Default::default(),
            }),
            multisample: wgpu::MultisampleState::default(),
            multiview_mask: None,
            cache: None,
        });

        let substep_uniform_bufs = (0..MAX_SUBSTEPS)
            .map(|i| {
                device.create_buffer(&wgpu::BufferDescriptor {
                    label: Some(&format!("ribbon_uniform_buf_{i}")),
                    size: std::mem::size_of::<RibbonParamsUniform>() as u64,
                    usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
                    mapped_at_creation: false,
                })
            })
            .collect();
        let states_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ribbon_states_buf"),
            size: (cap as u64) * (std::mem::size_of::<ParticleState>() as u64),
            usage: wgpu::BufferUsages::STORAGE,
            mapped_at_creation: false,
        });
        let trails_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("ribbon_trails_buf"),
            size: (cap as u64) * (std::mem::size_of::<ParticleTrail>() as u64),
            usage: wgpu::BufferUsages::STORAGE,
            mapped_at_creation: false,
        });

        let (depth_tex, depth_view) = Self::create_depth(device, width.max(1), height.max(1));

        Self {
            advect_pipeline,
            render_pipeline,
            advect_bgl,
            render_uniform_bgl,
            render_storage_bgl,
            substep_uniform_bufs,
            states_buf,
            trails_buf,
            depth_tex,
            depth_view,
            depth_size: (width.max(1), height.max(1)),
            capacity: cap,
            frame_index: 0,
        }
    }

    fn create_depth(device: &wgpu::Device, w: u32, h: u32) -> (wgpu::Texture, wgpu::TextureView) {
        let tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("ribbon_depth_tex"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Depth32Float,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let view = tex.create_view(&wgpu::TextureViewDescriptor::default());
        (tex, view)
    }

    pub fn reset(&mut self) {
        self.frame_index = 0;
    }

