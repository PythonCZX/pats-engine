# PATS Engine

![Points as Tori GPU SDF Modes](assets/hero_pat_sdf.png)

**P**oints-**A**s-**T**ori **S**DF Engine evaluates signed distance fields directly on raw, unmeshed point clouds on the GPU using the Points as Tori (PAT) representation. Three visual styles are implemented: gradient-index (GRIN) optical lensing, curvature-flow silk ribbons, and real-time Walk-on-Spheres volumetric PDE fields.

PATS Engine is built in Rust with `wgpu` and Slang shaders compiling to WGSL (for the WebGPU target) and SPIR-V (for the Vulkan target), It is also built on Python torus-fitting and Morton LBVH construction.

Validated for SDF accuracy [eikonality](https://en.wikipedia.org/wiki/Eikonal_equation), sub-linear spatial query scaling with point-cloud size, and WGSL/SPIR-V parity.

## Requirements

* Rust 1.80+ (with `wasm32-unknown-unknown` target for WebGPU builds)
* Slang compiler (`slangc`)
* Python 3.10+ (for offline `.ply` to `.patb` preprocessing)
* WebGPU-capable browser or Vulkan 1.2+ GPU

## Usage

```bash
# Preprocess a point cloud into a packed .patb LBVH asset
python preprocess/export_patb.py <input.ply> -o <output.patb>

# Run Vulkan build
cargo run --release -- <output.patb> --mode <grin|ribbons|wos>

# Build WebGPU target
trunk serve --release
```
