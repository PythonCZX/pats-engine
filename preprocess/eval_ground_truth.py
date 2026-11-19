#!/usr/bin/env python3
# ground truth eval
"""Evaluate PAT SDF accuracy & density-shift stress tests against analytical ground truth."""

from __future__ import annotations

import argparse
import json
import struct
from pathlib import Path
from typing import Dict, Tuple

import numpy as np
from scipy.spatial import cKDTree

from export_patb import export_patb
from gen_gt_cloud import eval_sphere_gt, eval_torus_gt, sample_valid_queries


def load_patb(path: Path) -> Tuple[np.ndarray, np.ndarray, np.ndarray]:
    with open(path, "rb") as f:
        header = f.read(64)
        magic, ver, n_tori, n_nodes = struct.unpack("<4sIII", header[:16])
        assert magic == b"PATB" and ver == 1
        tori = np.frombuffer(f.read(n_tori * 64), dtype="<f4").reshape(n_tori, 16)
        _nodes = f.read(n_nodes * 32)
        pts_h = np.frombuffer(f.read(n_tori * 16), dtype="<f4").reshape(n_tori, 4)
    return tori, pts_h[:, :3], pts_h[:, 3]


def eval_pat_cpu(
    tori: np.ndarray,
    points: np.ndarray,
    queries: np.ndarray,
    k: int = 24,
    lambda_scale: float = 1.0,
) -> Tuple[np.ndarray, np.ndarray]:
    tree = cKDTree(points)
    dists, idx = tree.query(queries, k=min(k, len(points)), workers=-1)
    q = queries[:, None, :]
    p_i = points[idx]
    diff = q - p_i
    d = np.maximum(dists, 1e-7)
    d_min = d.min(axis=1, keepdims=True)
    shift = np.maximum(0.5 * d.max(axis=1, keepdims=True), 1e-5)
    lam = lambda_scale * 64.0 / shift
    w = np.exp(-lam * (d - d_min))

    t_q = tori[idx]
    centers = t_q[:, :, 0:3]
    R = t_q[:, :, 3]
    axes = t_q[:, :, 4:7]
    r_signed = t_q[:, :, 7]

    r_vec = q - centers
    proj = np.sum(r_vec * axes, axis=-1)
    r_perp = r_vec - proj[:, :, None] * axes
    v = np.linalg.norm(r_perp, axis=-1)
    u0 = v - R
    u_len = np.sqrt(u0 * u0 + proj * proj)
    s = np.where(r_signed >= 0.0, 1.0, -1.0)
    g_z = s * (u_len - np.abs(r_signed))

    # Gradient of single torus SDF (exact, singularity-safe for R ~ 0 spheres)
    is_sphere = np.abs(R) < 1e-5
    r_len = np.linalg.norm(r_vec, axis=-1)
    grad_sphere = s[:, :, None] * (r_vec / np.maximum(r_len[:, :, None], 1e-7))
    u_inv = 1.0 / np.maximum(u_len, 1e-7)
    v_dir = np.where(v[:, :, None] > 1e-7, r_perp / np.maximum(v[:, :, None], 1e-7), 0.0)
    grad_torus = s[:, :, None] * ((u0 * u_inv)[:, :, None] * v_dir + (proj * u_inv)[:, :, None] * axes)
    grad_g = np.where(is_sphere[:, :, None], grad_sphere, grad_torus)

    r_hat = np.where(dists[:, :, None] > 1e-7, diff / np.maximum(dists[:, :, None], 1e-7), 0.0)
    norm_sum = np.sum(w, axis=1, keepdims=True)
    A = np.sum(w[:, :, None] * (grad_g - lam[:, :, None] * r_hat * g_z[:, :, None]), axis=1) / norm_sum
    B = lam * np.sum(w[:, :, None] * r_hat, axis=1) / norm_sum
    dist = np.sum(w * g_z, axis=1) / norm_sum[:, 0]
    grad = A + dist[:, None] * B
    return dist, grad


def compute_metrics(pred_sdf: np.ndarray, pred_grad: np.ndarray, gt_sdf: np.ndarray, gt_grad: np.ndarray) -> Dict[str, float]:
    rmse = float(np.sqrt(np.mean((pred_sdf - gt_sdf) ** 2)))
    mae = float(np.mean(np.abs(pred_sdf - gt_sdf)))
    gnorm = np.linalg.norm(pred_grad, axis=1)
    eikonal = float(np.mean(np.abs(gnorm - 1.0)))
    cos_sim = float(np.mean(np.sum(pred_grad * gt_grad, axis=1) / np.maximum(gnorm, 1e-8)))
    return {
        "rmse": rmse,
        "mae": mae,
        "mean_eikonal_error": eikonal,
        "mean_grad_cosine": cos_sim,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify PAT SDF ground-truth accuracy and density-shift stress tests.")
    parser.add_argument("--fixtures-dir", type=Path, default=Path("data/fixtures"))
    parser.add_argument("--patb-dir", type=Path, default=Path("data/patb"))
    parser.add_argument("--out-json", type=Path, default=Path("data/patb/eval_stress_report.json"))
    args = parser.parse_args()

    args.patb_dir.mkdir(parents=True, exist_ok=True)
    report: Dict[str, dict] = {}

    for shape in ["sphere", "torus"]:
        ply_path = args.fixtures_dir / f"{shape}_100k.ply"
        patb_path = args.patb_dir / f"{shape}_100k.patb"
        export_patb(ply_path, patb_path, fitter="monge-jet")

        with open(args.fixtures_dir / f"{shape}_gt_100k.json", "r", encoding="utf-8") as f:
            gt = json.load(f)
        queries = np.array(gt["queries"], dtype=np.float32)
        gt_sdf = np.array(gt["sdf"], dtype=np.float32)
        gt_grad = np.array(gt["grad"], dtype=np.float32)

        tori, pts, _ = load_patb(patb_path)
        pred_sdf, pred_grad = eval_pat_cpu(tori, pts, queries)
        report[f"{shape}_100k_clean"] = compute_metrics(pred_sdf, pred_grad, gt_sdf, gt_grad)

        # Density-shift stress tests: 50% and 25% subsampling + Gaussian noise (sigma = 0.002)
        for pct, frac in [("50pct", 0.5), ("25pct", 0.25)]:
            stress_patb = args.patb_dir / f"{shape}_{pct}_noisy.patb"
            export_patb(ply_path, stress_patb, fitter="monge-jet", subsample=frac, noise_sigma=0.002)
            stori, spts, _ = load_patb(stress_patb)
            spred_sdf, spred_grad = eval_pat_cpu(stori, spts, queries)
            report[f"{shape}_{pct}_sigma0.002"] = compute_metrics(spred_sdf, spred_grad, gt_sdf, gt_grad)

    # Also export 50k and 500k sphere clouds for GPU scaling check
    for tag in ["50k", "500k"]:
        export_patb(args.fixtures_dir / f"sphere_{tag}.ply", args.patb_dir / f"sphere_{tag}.patb", fitter="monge-jet")

    with open(args.out_json, "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
