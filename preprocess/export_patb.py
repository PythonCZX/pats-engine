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


