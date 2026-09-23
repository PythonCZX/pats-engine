#!/usr/bin/env python3
"""Offline PAT preprocessing: PLY -> Torus Fitting -> 30-bit Morton LBVH -> .patb binary asset."""

from __future__ import annotations

import argparse
import os
import pickle
import struct
import time
from pathlib import Path
from typing import Optional, Tuple

import numpy as np
from scipy.spatial import cKDTree

DEFAULT_MODEL_PATH = Path(__file__).resolve().parent / "models" / "FundamentalFormPredictor.pkl"
PATB_MAGIC = b"PATB"
PATB_VERSION = 1
LEAF_SIZE = 8
MAX_TORUS_RADIUS = 50.0


# ---------------------------------------------------------------------------
# PLY Reader (supports binary_little_endian and ascii, with optional colors)
# ---------------------------------------------------------------------------

def read_ply(path: Path) -> Tuple[np.ndarray, np.ndarray, Optional[np.ndarray]]:
    with open(path, "rb") as f:
        header_lines = []
        while True:
            line = f.readline()
            if not line:
                raise ValueError(f"Unexpected EOF in PLY header: {path}")
            decoded = line.decode("ascii", errors="replace").strip()
            header_lines.append(decoded)
            if decoded == "end_header":
                break

        fmt = "ascii"
        n_verts = 0
        props = []
        in_vertex = False
        for line in header_lines:
            parts = line.split()
            if not parts:
                continue
            if parts[0] == "format":
                fmt = parts[1]
            elif parts[0] == "element":
                in_vertex = parts[1] == "vertex"
                if in_vertex:
                    n_verts = int(parts[2])
            elif parts[0] == "property" and in_vertex:
                props.append((parts[1], parts[2]))

        prop_names = [name for _, name in props]
        if fmt == "binary_little_endian":
            dtype_map = {
                "float": "<f4", "float32": "<f4",
                "double": "<f8", "float64": "<f8",
                "uchar": "u1", "uint8": "u1",
                "int": "<i4", "int32": "<i4",
                "uint": "<u4", "uint32": "<u4",
            }
            dt = np.dtype([(name, dtype_map[ptype]) for ptype, name in props])
            raw = np.frombuffer(f.read(n_verts * dt.itemsize), dtype=dt, count=n_verts)
            pts = np.stack([raw["x"], raw["y"], raw["z"]], axis=1).astype(np.float32)
            if "nx" in prop_names and "ny" in prop_names and "nz" in prop_names:
                nrms = np.stack([raw["nx"], raw["ny"], raw["nz"]], axis=1).astype(np.float32)
            else:
                nrms = estimate_normals_pca(pts)
            colors = None
            if "red" in prop_names and "green" in prop_names and "blue" in prop_names:
                colors = np.stack([raw["red"], raw["green"], raw["blue"]], axis=1).astype(np.float32) / 255.0
            return pts, nrms, colors

        elif fmt == "ascii":
            idx = {name: i for i, name in enumerate(prop_names)}
            rows = []
            for _ in range(n_verts):
                vals = [float(v) for v in f.readline().decode("ascii").split()]
                rows.append(vals)
            arr = np.array(rows, dtype=np.float32)
            pts = arr[:, [idx["x"], idx["y"], idx["z"]]]
            if "nx" in idx and "ny" in idx and "nz" in idx:
                nrms = arr[:, [idx["nx"], idx["ny"], idx["nz"]]]
            else:
                nrms = estimate_normals_pca(pts)
            colors = None
            if "red" in idx and "green" in idx and "blue" in idx:
                colors = arr[:, [idx["red"], idx["green"], idx["blue"]]] / 255.0
            return pts, nrms, colors

        else:
            raise ValueError(f"Unsupported PLY format '{fmt}' in {path}")


def estimate_normals_pca(pts: np.ndarray, k: int = 16) -> np.ndarray:
    tree = cKDTree(pts)
    _, idx = tree.query(pts, k=min(k, len(pts)))
    nbrs = pts[idx]
    centered = nbrs - nbrs.mean(axis=1, keepdims=True)
    cov = np.einsum("bki,bkj->bij", centered, centered)
    _, vecs = np.linalg.eigh(cov)
    nrms = vecs[:, :, 0]
    nrms /= np.maximum(np.linalg.norm(nrms, axis=-1, keepdims=True), 1e-8)
    return nrms.astype(np.float32)


# ---------------------------------------------------------------------------
# Fundamental Form Predictors
# ---------------------------------------------------------------------------

def orthonormal_basis(n: np.ndarray) -> Tuple[np.ndarray, np.ndarray]:
    n_hat = n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-10)
    u = np.where(
        np.abs(n_hat[..., :1]) > 0.9,
        np.array([0.0, 1.0, 0.0], dtype=n.dtype),
        np.array([1.0, 0.0, 0.0], dtype=n.dtype),
    )
    s = np.cross(n_hat, u)
    s_hat = s / np.maximum(np.linalg.norm(s, axis=-1, keepdims=True), 1e-10)
    t_hat = np.cross(n_hat, s_hat)
    return s_hat, t_hat


def predict_forms_monge_jet(
    points: np.ndarray,
    normals: np.ndarray,
    k_neighbors: int = 48,
    chunk_size: int = 50_000,
    normal_weight: float = 0.25,
) -> Tuple[np.ndarray, np.ndarray]:
    """Vectorized normal-regularized weighted Monge-jet regression over k-NN neighborhoods."""
    n_pts = len(points)
    k = min(k_neighbors, n_pts)
    tree = cKDTree(points)
    dists_all, idx_all = tree.query(points, k=k, workers=-1)
    h_local = np.mean(dists_all[:, 1:], axis=1).astype(np.float32)

    coeffs = np.zeros((n_pts, 6), dtype=np.float64)
    reg_eye = 1e-7 * np.eye(6, dtype=np.float64)[None, :, :]

    for start in range(0, n_pts, chunk_size):
        end = min(start + chunk_size, n_pts)
        idx = idx_all[start:end]
        pts_b = points[idx].astype(np.float64)
        nrm_b = normals[idx].astype(np.float64)
        c_p = pts_b[:, 0:1, :]
        c_n = nrm_b[:, 0:1, :]
        c_n = c_n / np.maximum(np.linalg.norm(c_n, axis=-1, keepdims=True), 1e-12)

        s_hat, t_hat = orthonormal_basis(c_n)
        diff = pts_b - c_p
        S = np.sum(diff * s_hat, axis=-1)
        T = np.sum(diff * t_hat, axis=-1)
        H = np.sum(diff * c_n, axis=-1)

        scale = np.maximum(np.max(np.sqrt(S * S + T * T), axis=-1, keepdims=True), 1e-6)
        Sn = S / scale
        Tn = T / scale
        Hn = H / scale

        # Gaussian radial weights on local patch
        r2 = Sn * Sn + Tn * Tn
        w = np.exp(-2.0 * r2)  # (B, K)

        # Height equations: Hn = a00 + a01*Tn + a10*Sn + a11*Sn*Tn + a02*Tn^2 + a20*Sn^2
        ones = np.ones_like(Sn)
        zeros = np.zeros_like(Sn)
        A_h = np.stack([ones, Tn, Sn, Sn * Tn, Tn * Tn, Sn * Sn], axis=-1)  # (B, K, 6)

        # Normal derivative equations where neighbor normal aligns with center normal
        ns = np.sum(nrm_b * s_hat, axis=-1)
        nt = np.sum(nrm_b * t_hat, axis=-1)
        nn = np.sum(nrm_b * c_n, axis=-1)
        valid_n = nn > 0.35
        nn_safe = np.where(valid_n, nn, 1.0)
        slope_s = np.where(valid_n, -ns / nn_safe, 0.0)
        slope_t = np.where(valid_n, -nt / nn_safe, 0.0)
        wn = np.where(valid_n, normal_weight * w, 0.0)

        # dQ/dSn = a10 + a11*Tn + 2*a20*Sn
        A_ns = np.stack([zeros, zeros, ones, Tn, zeros, 2.0 * Sn], axis=-1)
        # dQ/dTn = a01 + a11*Sn + 2*a02*Tn
        A_nt = np.stack([zeros, ones, zeros, Sn, 2.0 * Tn, zeros], axis=-1)

        wA_h = A_h * w[:, :, None]
        wA_ns = A_ns * wn[:, :, None]
        wA_nt = A_nt * wn[:, :, None]

        ATA = (
            np.einsum("bki,bkj->bij", wA_h, A_h)
            + np.einsum("bki,bkj->bij", wA_ns, A_ns)
            + np.einsum("bki,bkj->bij", wA_nt, A_nt)
            + reg_eye
        )
        ATb = (
            np.einsum("bki,bk->bi", wA_h, Hn)
            + np.einsum("bki,bk->bi", wA_ns, slope_s)
            + np.einsum("bki,bk->bi", wA_nt, slope_t)
        )
        c = np.linalg.solve(ATA, ATb[..., None])[..., 0]
        sc = scale[:, 0]
        coeffs[start:end] = np.stack(
            [c[:, 0] * sc, c[:, 1], c[:, 2], c[:, 3] / sc, c[:, 4] / sc, c[:, 5] / sc],
            axis=-1,
        )

    return coeffs, h_local


class _State(dict):
    def __setstate__(self, s):
        if isinstance(s, dict):
            self.update(s.get("_mapping", s))


class _GenericObj:
    def __init__(self, *a, **kw):
        pass

    def __setstate__(self, s):
        self.state = s


