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

    pub fn encode(
        &mut self,
        device: &wgpu::Device,
        queue: &wgpu::Queue,
        encoder: &mut wgpu::CommandEncoder,
        asset: &PatGpuAsset,
        profiler: &GpuProfiler,
        out_hdr_view: &wgpu::TextureView,
        camera: &CameraState,
        params: &SceneParams,
        width: u32,
        height: u32,
        advection_substeps: u32,
    ) {
        if self.depth_size != (width, height) {
            let (tex, view) = Self::create_depth(device, width, height);
            self.depth_tex = tex;
            self.depth_view = view;
            self.depth_size = (width, height);
        }

        let num_particles = params.ribbon_particles.clamp(64, self.capacity);
        let aspect = (width as f32) / (height.max(1) as f32);
        let vp = camera.view_proj(aspect);
        let cam_pos = camera.eye_pos();

        let steps = advection_substeps.clamp(1, MAX_SUBSTEPS as u32);
        let mut last_u_buf = &self.substep_uniform_bufs[0];
        for sub in 0..steps {
            let u_buf = &self.substep_uniform_bufs[sub as usize];
            last_u_buf = u_buf;
            let advect_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("ribbon_advect_bg"),
                layout: &self.advect_bgl,
                entries: &[
                    wgpu::BindGroupEntry {
                        binding: 0,
                        resource: u_buf.as_entire_binding(),
                    },
                    wgpu::BindGroupEntry {
                        binding: 1,
                        resource: asset.tori_buffer.as_entire_binding(),
                    },
                    wgpu::BindGroupEntry {
                        binding: 2,
                        resource: asset.bvh_buffer.as_entire_binding(),
                    },
                    wgpu::BindGroupEntry {
                        binding: 3,
                        resource: asset.points_buffer.as_entire_binding(),
                    },
                    wgpu::BindGroupEntry {
                        binding: 4,
                        resource: self.states_buf.as_entire_binding(),
                    },
                    wgpu::BindGroupEntry {
                        binding: 5,
                        resource: self.trails_buf.as_entire_binding(),
                    },
                    wgpu::BindGroupEntry {
                        binding: 6,
                        resource: profiler.counter_buffer().as_entire_binding(),
                    },
                ],
            });
            let uniform = RibbonParamsUniform {
                view_proj: vp.to_cols_array_2d(),
                cam_pos: [cam_pos.x, cam_pos.y, cam_pos.z, 1.0],
                guide_vec: [0.0, 1.0, 0.25, params.ribbon_curl_gamma],
                num_particles,
                num_tori: asset.header.num_tori,
                num_nodes: asset.header.num_nodes,
                k_neighbors: params.k_neighbors,
                lambda_scale: asset.header.lambda_scale,
                dt: params.ribbon_dt,
                time: params.time + (sub as f32) * params.ribbon_dt,
                ribbon_width: params.ribbon_width,
                noise_freq: params.ribbon_noise_freq,
                max_age: params.ribbon_max_age,
                frame_index: self.frame_index,
                pad0: 0,
            };
            queue.write_buffer(u_buf, 0, bytemuck::bytes_of(&uniform));

            let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                label: Some("ribbon_advect_pass"),
                timestamp_writes: if sub == 0 {
                    profiler.compute_timestamp_writes()
                } else {
                    None
                },
            });
            cpass.set_pipeline(&self.advect_pipeline);
            cpass.set_bind_group(0, &advect_bg, &[]);
            cpass.dispatch_workgroups((num_particles + 63) / 64, 1, 1);
            self.frame_index = self.frame_index.wrapping_add(1);
        }

        let r_u_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("ribbon_render_u_bg"),
            layout: &self.render_uniform_bgl,
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: last_u_buf.as_entire_binding(),
            }],
        });
        let r_s_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("ribbon_render_s_bg"),
            layout: &self.render_storage_bgl,
            entries: &[
                wgpu::BindGroupEntry {
                    binding: 0,
                    resource: self.states_buf.as_entire_binding(),
                },
                wgpu::BindGroupEntry {
                    binding: 1,
                    resource: self.trails_buf.as_entire_binding(),
                },
            ],
        });

        let mut rpass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("ribbon_render_pass"),
            color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                view: out_hdr_view,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations {
                    load: wgpu::LoadOp::Clear(wgpu::Color {
                        r: 0.0024,
                        g: 0.0030,
                        b: 0.0048,
                        a: 1.0,
                    }),
                    store: wgpu::StoreOp::Store,
                },
            })],
            depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                view: &self.depth_view,
                depth_ops: Some(wgpu::Operations {
                    load: wgpu::LoadOp::Clear(1.0),
                    store: wgpu::StoreOp::Store,
                }),
                stencil_ops: None,
            }),
            timestamp_writes: None,
            occlusion_query_set: None,
            multiview_mask: None,
        });
        rpass.set_pipeline(&self.render_pipeline);
        rpass.set_bind_group(0, &r_u_bg, &[]);
        rpass.set_bind_group(1, &r_s_bg, &[]);
        rpass.draw(0..16, 0..num_particles);
    }
}
