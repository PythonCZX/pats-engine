#!/usr/bin/env python3
"""Generate deterministic analytical ground-truth point clouds (.ply) and SDF query fixtures (.json)."""

from __future__ import annotations

import argparse
import json
import os
import struct
from pathlib import Path
import numpy as np


SPHERE_RADIUS = 0.6
TORUS_MAJOR_R = 0.500
TORUS_MINOR_R = 0.2


def write_binary_ply(path: Path, points: np.ndarray, normals: np.ndarray) -> None:
    """Write binary little-endian PLY with float32 xyz and nx ny nz."""
    assert points.shape == normals.shape and points.ndim == 2 and points.shape[1] == 3
    n = points.shape[0]
    header = (
        "ply\n"
        "format binary_little_endian 1.0\n"
        f"element vertex {n}\n"
        "property float x\n"
        "property float y\n"
        "property float z\n"
        "property float nx\n"
        "property float ny\n"
        "property float nz\n"
        "end_header\n"
    ).encode("ascii")
    data = np.hstack([points.astype(np.float32), normals.astype(np.float32)])
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "wb") as f:
        f.write(header)
        f.write(np.ascontiguousarray(data, dtype="<f4").tobytes())


def sample_sphere(n_points: int, rng: np.random.Generator, radius: float = SPHERE_RADIUS):
    # Deterministic uniform sampling on S^2
    pts = rng.normal(size=(n_points, 3))
    norms = np.linalg.norm(pts, axis=1, keepdims=True)
    normals = pts / np.maximum(norms, 1e-12)
    points = radius * normals
    return points.astype(np.float32), normals.astype(np.float32)


def eval_sphere_gt(queries: np.ndarray, radius: float = SPHERE_RADIUS):
    r = np.linalg.norm(queries, axis=1)
    sdf = r - radius
    grad = queries / np.maximum(r[:, None], 1e-12)
    return sdf.astype(np.float32), grad.astype(np.float32)


def sample_torus(
    n_points: int,
    rng: np.random.Generator,
    major_r: float = TORUS_MAJOR_R,
    minor_r: float = TORUS_MINOR_R,
):
    # Uniform surface-area rejection sampling on the torus
    thetas = []
    phis = []
    collected = 0
    while collected < n_points:
        batch = max((n_points - collected) * 2, 1024)
        th = rng.uniform(0.0, 2.0 * np.pi, size=batch)
        ph = rng.uniform(0.0, 2.0 * np.pi, size=batch)
        acc = rng.uniform(0.0, major_r + minor_r, size=batch)
        keep = acc <= (major_r + minor_r * np.cos(ph))
        thetas.append(th[keep])
        phis.append(ph[keep])
        collected += int(np.sum(keep))
    theta = np.concatenate(thetas)[:n_points]
    phi = np.concatenate(phis)[:n_points]

    cos_th = np.cos(theta)
    sin_th = np.sin(theta)
    cos_ph = np.cos(phi)
    sin_ph = np.sin(phi)

    ring = major_r + minor_r * cos_ph
    points = np.stack([ring * cos_th, ring * sin_th, minor_r * sin_ph], axis=1)
    normals = np.stack([cos_ph * cos_th, cos_ph * sin_th, sin_ph], axis=1)
    return points.astype(np.float32), normals.astype(np.float32)


def eval_torus_gt(
    queries: np.ndarray,
    major_r: float = TORUS_MAJOR_R,
    minor_r: float = TORUS_MINOR_R,
):
    x = queries[:, 0]
    y = queries[:, 1]
    z = queries[:, 2]
    rho = np.sqrt(x * x + y * y)
    u0 = rho - major_r
    u_len = np.sqrt(u0 * u0 + z * z)
    sdf = u_len - minor_r

    scale_xy = u0 / (np.maximum(rho, 1e-12) * np.maximum(u_len, 1e-12))
    grad = np.stack(
        [
            scale_xy * x,
            scale_xy * y,
            z / np.maximum(u_len, 1e-12),
        ],
        axis=1,
    )
    return sdf.astype(np.float32), grad.astype(np.float32)


def sample_valid_queries(shape: str, n_queries: int, rng: np.random.Generator) -> np.ndarray:
    """Sample deterministic query points inside [-0.95, 0.95]^3 avoiding medial singularities."""
    collected = []
    total = 0
    while total < n_queries:
        batch = max((n_queries - total) * 2, 2048)
        # Mix near-surface and ambient box queries so both regimes are tested
        half = batch // 2
        box_q = rng.uniform(-0.95, 0.95, size=(half, 3))
        if shape == "sphere":
            surf_pts, surf_n = sample_sphere(batch - half, rng)
        else:
            surf_pts, surf_n = sample_torus(batch - half, rng)
        offsets = rng.uniform(-0.15, 0.15, size=(batch - half, 1))
        near_q = surf_pts + offsets * surf_n
        q = np.vstack([box_q, near_q])

        if shape == "sphere":
            r = np.linalg.norm(q, axis=1)
            valid = r > 0.08
        else:
            rho = np.sqrt(q[:, 0] ** 2 + q[:, 1] ** 2)
            u_len = np.sqrt((rho - TORUS_MAJOR_R) ** 2 + q[:, 2] ** 2)
            valid = (rho > 0.08) & (u_len > 0.06)

        q_valid = q[valid]
        collected.append(q_valid)
        total += len(q_valid)

    return np.vstack(collected)[:n_queries].astype(np.float32)


def save_gt_json(
    path: Path,
    shape: str,
    params: dict,
    queries: np.ndarray,
    sdf: np.ndarray,
    grad: np.ndarray,
) -> None:
    payload = {
        "shape": shape,
        "params": params,
        "num_queries": int(queries.shape[0]),
        "queries": np.round(queries.astype(np.float64), 7).tolist(),
        "sdf": np.round(sdf.astype(np.float64), 7).tolist(),
        "grad": np.round(grad.astype(np.float64), 7).tolist(),
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(payload, f)


def main() -> None:
    parser = argparse.ArgumentParser(description="Generate frozen analytical GT fixtures.")
    parser.add_argument("--out-dir", type=Path, default=Path("data/fixtures"))
    parser.add_argument("--seed", type=int, default=42)
    args = parser.parse_args()

    rng = np.random.default_rng(args.seed)
    out_dir: Path = args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)

    # 100k point clouds for sphere and torus
    sp_pts_100k, sp_nrm_100k = sample_sphere(100_000, rng)
    write_binary_ply(out_dir / "sphere_100k.ply", sp_pts_100k, sp_nrm_100k)

    tr_pts_100k, tr_nrm_100k = sample_torus(100_000, rng)
    write_binary_ply(out_dir / "torus_100k.ply", tr_pts_100k, tr_nrm_100k)

    # 50k and 500k clouds for sub-linear scaling check
    sp_pts_50k, sp_nrm_50k = sample_sphere(50_000, rng)
    write_binary_ply(out_dir / "sphere_50k.ply", sp_pts_50k, sp_nrm_50k)

    sp_pts_500k, sp_nrm_500k = sample_sphere(500_000, rng)
    write_binary_ply(out_dir / "sphere_500k.ply", sp_pts_500k, sp_nrm_500k)

    # 10k and 100k ground truth queries for sphere and torus
    for count, suffix in [(10_000, "10k"), (100_000, "100k")]:
        q_sp = sample_valid_queries("sphere", count, rng)
        sdf_sp, grad_sp = eval_sphere_gt(q_sp)
        save_gt_json(
            out_dir / f"sphere_gt_{suffix}.json",
            "sphere",
            {"radius": SPHERE_RADIUS},
            q_sp,
            sdf_sp,
            grad_sp,
        )

        q_tr = sample_valid_queries("torus", count, rng)
        sdf_tr, grad_tr = eval_torus_gt(q_tr)
        save_gt_json(
            out_dir / f"torus_gt_{suffix}.json",
            "torus",
            {"major_r": TORUS_MAJOR_R, "minor_r": TORUS_MINOR_R},
            q_tr,
            sdf_tr,
            grad_tr,
        )

    print(f"Generated frozen analytical GT fixtures in {out_dir}")


if __name__ == "__main__":
    main()
