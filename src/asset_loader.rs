use std::path::Path;

use anyhow::{bail, Context, Result};
use bytemuck::{Pod, Zeroable};
use wgpu::util::DeviceExt;

pub const PATB_MAGIC: &[u8; 4] = b"PATB";
pub const PATB_VERSION: u32 = 1;

#[repr(C)]
#[derive(Clone, Copy, Debug, Pod, Zeroable)]
pub struct PatbHeader {
    pub magic: [u8; 4],
    pub version: u32,
    pub num_tori: u32,
    pub num_nodes: u32,
    pub bbox_min: [f32; 3],
    pub h_max: f32,
    pub bbox_max: [f32; 3],
    pub lambda_scale: f32,
    pub reserved: [u32; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Pod, Zeroable)]
pub struct TorusPrimitive {
    pub center_major_r: [f32; 4],
    pub axis_minor_r: [f32; 4],
    pub normal_weight: [f32; 4],
    pub meta: [f32; 4],
}

#[repr(C)]
#[derive(Clone, Copy, Debug, Pod, Zeroable)]
pub struct BvhNode {
    pub aabb_min: [f32; 3],
    pub left_or_start: u32,
    pub aabb_max: [f32; 3],
    pub right_or_count: u32,
}

pub struct PatAssetData {
    pub header: PatbHeader,
    pub tori: Vec<TorusPrimitive>,
    pub bvh_nodes: Vec<BvhNode>,
    pub points_h: Vec<[f32; 4]>,
}

impl PatAssetData {
    pub fn from_bytes(bytes: &[u8]) -> Result<Self> {
        let header_size = std::mem::size_of::<PatbHeader>();
        if bytes.len() < header_size {
            bail!("PATB file too small ({} bytes)", bytes.len());
        }
        let header: PatbHeader = *bytemuck::from_bytes(&bytes[..header_size]);
        if &header.magic != PATB_MAGIC {
            bail!("Invalid PATB magic: {:?}", header.magic);
        }
        if header.version != PATB_VERSION {
            bail!("Unsupported .patb version: {}", header.version);
        }

        let n_tori = header.num_tori as usize;
        let n_nodes = header.num_nodes as usize;
        let tori_bytes = n_tori * std::mem::size_of::<TorusPrimitive>();
        let nodes_bytes = n_nodes * std::mem::size_of::<BvhNode>();
        let pts_bytes = n_tori * std::mem::size_of::<[f32; 4]>();
        let expected = header_size + tori_bytes + nodes_bytes + pts_bytes;
        if bytes.len() != expected {
            bail!(
                "PATB size mismatch: expected {expected} bytes, got {}",
                bytes.len()
            );
        }

        let mut offset = header_size;
        let tori: Vec<TorusPrimitive> =
            bytemuck::cast_slice(&bytes[offset..offset + tori_bytes]).to_vec();
        offset += tori_bytes;
        let bvh_nodes: Vec<BvhNode> =
            bytemuck::cast_slice(&bytes[offset..offset + nodes_bytes]).to_vec();
        offset += nodes_bytes;
        let points_h: Vec<[f32; 4]> =
            bytemuck::cast_slice(&bytes[offset..offset + pts_bytes]).to_vec();

        Ok(Self {
            header,
            tori,
            bvh_nodes,
            points_h,
        })
    }

    pub fn from_file(path: &Path) -> Result<Self> {
        let bytes = std::fs::read(path)
            .with_context(|| format!("failed reading PATB asset {}", path.display()))?;
        Self::from_bytes(&bytes)
    }

    pub fn upload(&self, device: &wgpu::Device) -> PatGpuAsset {
        let tori_buffer = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("pat_tori_buffer"),
            contents: bytemuck::cast_slice(&self.tori),
            usage: wgpu::BufferUsages::STORAGE,
        });
        let bvh_buffer = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("pat_lbvh_buffer"),
            contents: bytemuck::cast_slice(&self.bvh_nodes),
            usage: wgpu::BufferUsages::STORAGE,
        });
        let points_buffer = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("pat_points_h_buffer"),
            contents: bytemuck::cast_slice(&self.points_h),
            usage: wgpu::BufferUsages::STORAGE,
        });

        PatGpuAsset {
            header: self.header,
            tori_buffer,
            bvh_buffer,
            points_buffer,
        }
    }
}

pub struct PatGpuAsset {
    pub header: PatbHeader,
    pub tori_buffer: wgpu::Buffer,
    pub bvh_buffer: wgpu::Buffer,
    pub points_buffer: wgpu::Buffer,
}
