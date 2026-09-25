pub mod asset_loader {
    use bytemuck::{Pod, Zeroable};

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
        pub aabb_min_left: [f32; 4],
        pub aabb_max_right: [f32; 4],
    }
}
