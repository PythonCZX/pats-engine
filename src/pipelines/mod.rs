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

