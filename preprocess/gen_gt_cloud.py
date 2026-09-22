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
TORUS_MAJOR_R = 0.5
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


