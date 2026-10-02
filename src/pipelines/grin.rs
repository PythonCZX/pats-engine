use bytemuck::{Pod, Zeroable};

use crate::asset_loader::PatGpuAsset;
use crate::pipelines::{CameraState, SceneParams};
use crate::profiler::GpuProfiler;

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
pub struct GrinParamsUniform {
    pub cam_pos: [f32; 4],
    pub cam_fwd: [f32; 4],
    pub cam_right: [f32; 4],
    pub cam_up: [f32; 4],
    pub bbox_min_tau: [f32; 4],
    pub bbox_max_pad: [f32; 4],
    pub width: u32,
    pub height: u32,
    pub num_nodes: u32,
    pub k_neighbors: u32,
    pub lambda_scale: f32,
    pub alpha: f32,
    pub beta: f32,
    pub dispersion: f32,
    pub step_size: f32,
    pub max_steps: u32,
    pub channel_scale: f32,
    pub channel_id: u32,
}

#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct GrinRayState {
    pos_rem: [f32; 4],
    mom_caustic: [f32; 4],
    tint_minphi: [f32; 4],
    exit_flags: [f32; 4],
}

pub struct GrinPipeline {
    init_pipeline: wgpu::ComputePipeline,
    step_pipeline: wgpu::ComputePipeline,
    store_pipeline: wgpu::ComputePipeline,
    shade_pipeline: wgpu::ComputePipeline,
    bgl: wgpu::BindGroupLayout,
    channel_uniforms: [wgpu::Buffer; 3],
    states_buf: wgpu::Buffer,
    rgb_accum_buf: wgpu::Buffer,
    buf_size: (u32, u32),
}

impl GrinPipeline {
    pub fn new(device: &wgpu::Device) -> Self {
        let wgsl = include_str!("../../shaders/generated/wgsl/modes__grin_lensing.wgsl");
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("grin_lensing_shader"),
            source: wgpu::ShaderSource::Wgsl(wgsl.into()),
        });

        let bgl = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("grin_bgl"),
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
                    ty: wgpu::BindingType::StorageTexture {
                        access: wgpu::StorageTextureAccess::WriteOnly,
                        format: wgpu::TextureFormat::Rgba32Float,
                        view_dimension: wgpu::TextureViewDimension::D2,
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
            ],
        });

        let layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("grin_pl_layout"),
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

        let channel_uniforms = std::array::from_fn(|i| {
            device.create_buffer(&wgpu::BufferDescriptor {
                label: Some(&format!("grin_uniform_buf_{i}")),
                size: std::mem::size_of::<GrinParamsUniform>() as u64,
                usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
                mapped_at_creation: false,
            })
        });

        let (states_buf, rgb_accum_buf) = Self::create_state_buffers(device, 320, 240);

        Self {
            init_pipeline: make_pl("grin_init"),
            step_pipeline: make_pl("grin_step"),
            store_pipeline: make_pl("grin_channel_store"),
            shade_pipeline: make_pl("grin_shade"),
            bgl,
            channel_uniforms,
            states_buf,
            rgb_accum_buf,
            buf_size: (320, 240),
        }
    }

    fn create_state_buffers(device: &wgpu::Device, w: u32, h: u32) -> (wgpu::Buffer, wgpu::Buffer) {
        let px = (w.max(1) as u64) * (h.max(1) as u64);
        let states_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("grin_states_buf"),
            size: px * std::mem::size_of::<GrinRayState>() as u64,
            usage: wgpu::BufferUsages::STORAGE,
            mapped_at_creation: false,
        });
        let rgb_accum_buf = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("grin_rgb_accum_buf"),
            size: px * 16,
            usage: wgpu::BufferUsages::STORAGE,
            mapped_at_creation: false,
        });
        (states_buf, rgb_accum_buf)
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
    ) {
        if self.buf_size != (width, height) {
            let (s, r) = Self::create_state_buffers(device, width, height);
            self.states_buf = s;
            self.rgb_accum_buf = r;
            self.buf_size = (width, height);
        }

        let aspect = (width as f32) / (height.max(1) as f32);
        let (pos, fwd, right, up) = camera.basis_vectors(aspect);

        let channels: &[(u32, f32)] = if params.dispersion_enabled {
            &[(0, 1.0), (1, 0.84), (2, 1.18)]
        } else {
            &[(0, 1.0)]
        };

        let wg_x = (width + 7) / 8;
        let wg_y = (height + 7) / 8;

        for &(ch_id, ch_scale) in channels {
            let u_buf = &self.channel_uniforms[ch_id as usize];
            let uniform = GrinParamsUniform {
                cam_pos: [pos.x, pos.y, pos.z, 1.0],
                cam_fwd: [fwd.x, fwd.y, fwd.z, 0.0],
                cam_right: [right.x, right.y, right.z, 0.0],
                cam_up: [up.x, up.y, up.z, 0.0],
                bbox_min_tau: [
                    asset.header.bbox_min[0],
                    asset.header.bbox_min[1],
                    asset.header.bbox_min[2],
                    params.grin_tau,
                ],
                bbox_max_pad: [
                    asset.header.bbox_max[0],
                    asset.header.bbox_max[1],
                    asset.header.bbox_max[2],
                    0.0,
                ],
                width,
                height,
                num_nodes: asset.header.num_nodes,
                k_neighbors: params.k_neighbors,
                lambda_scale: asset.header.lambda_scale,
                alpha: params.grin_alpha,
                beta: params.grin_beta,
                dispersion: if params.dispersion_enabled { 1.0 } else { 0.0 },
                step_size: params.grin_step_size,
                max_steps: params.grin_max_steps,
                channel_scale: ch_scale,
                channel_id: ch_id,
            };
            queue.write_buffer(u_buf, 0, bytemuck::bytes_of(&uniform));

            let bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
                label: Some("grin_bg"),
                layout: &self.bgl,
                entries: &[
                    wgpu::BindGroupEntry { binding: 0, resource: u_buf.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 1, resource: asset.tori_buffer.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 2, resource: asset.bvh_buffer.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 3, resource: asset.points_buffer.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 4, resource: wgpu::BindingResource::TextureView(out_hdr_view) },
                    wgpu::BindGroupEntry { binding: 5, resource: profiler.counter_buffer().as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 6, resource: self.states_buf.as_entire_binding() },
                    wgpu::BindGroupEntry { binding: 7, resource: self.rgb_accum_buf.as_entire_binding() },
                ],
            });

            {
                let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                    label: Some("grin_init_pass"),
                    timestamp_writes: if ch_id == 0 {
                        profiler.compute_timestamp_begin()
                    } else {
                        None
                    },
                });
                cpass.set_pipeline(&self.init_pipeline);
                cpass.set_bind_group(0, &bg, &[]);
                cpass.dispatch_workgroups(wg_x, wg_y, 1);
            }

            let steps = params.grin_max_steps.clamp(8, 48);
            for _ in 0..steps {
                let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                    label: Some("grin_step_pass"),
                    timestamp_writes: None,
                });
                cpass.set_pipeline(&self.step_pipeline);
                cpass.set_bind_group(0, &bg, &[]);
                cpass.dispatch_workgroups(wg_x, wg_y, 1);
            }

            {
                let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
                    label: Some("grin_store_pass"),
                    timestamp_writes: None,
                });
                cpass.set_pipeline(&self.store_pipeline);
                cpass.set_bind_group(0, &bg, &[]);
                cpass.dispatch_workgroups(wg_x, wg_y, 1);
            }
        }

        let shade_bg = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("grin_shade_bg"),
            layout: &self.bgl,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: self.channel_uniforms[0].as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: asset.tori_buffer.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 2, resource: asset.bvh_buffer.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 3, resource: asset.points_buffer.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 4, resource: wgpu::BindingResource::TextureView(out_hdr_view) },
                wgpu::BindGroupEntry { binding: 5, resource: profiler.counter_buffer().as_entire_binding() },
                wgpu::BindGroupEntry { binding: 6, resource: self.states_buf.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 7, resource: self.rgb_accum_buf.as_entire_binding() },
            ],
        });
        let mut cpass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor {
            label: Some("grin_shade_pass"),
            timestamp_writes: profiler.compute_timestamp_end(),
        });
        cpass.set_pipeline(&self.shade_pipeline);
        cpass.set_bind_group(0, &shade_bg, &[]);
        cpass.dispatch_workgroups(wg_x, wg_y, 1);
    }
}
