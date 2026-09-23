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


def _reconstruct_array(fn, args, np_state, _jax_state):
    obj = fn(*args)
    obj.__setstate__(np_state)
    return obj


class _PatUnpickler(pickle.Unpickler):
    def find_class(self, m, n):
        if (m, n) == ("flax.nnx.statelib", "State"):
            return _State
        if (m, n) == ("jax._src.array", "_reconstruct_array"):
            return _reconstruct_array
        if m.startswith(("flax", "jax")):
            return type(n, (_GenericObj,), {})
        return super().find_class(m, n)


def _get_arr(node) -> np.ndarray:
    s = node.state
    return s["_raw_value"] if isinstance(s, dict) else s


def _layernorm(x: np.ndarray, p: dict, eps: float = 1e-6) -> np.ndarray:
    mean = x.mean(axis=-1, keepdims=True)
    var = x.var(axis=-1, keepdims=True)
    return (x - mean) / np.sqrt(var + eps) * _get_arr(p["scale"]) + _get_arr(p["bias"])


def _gelu(x: np.ndarray) -> np.ndarray:
    return 0.5 * x * (1.0 + np.tanh(np.sqrt(2.0 / np.pi) * (x + 0.044715 * x * x * x)))


def _softmax(x: np.ndarray) -> np.ndarray:
    e = np.exp(x - x.max(axis=-1, keepdims=True))
    return e / e.sum(axis=-1, keepdims=True)


def predict_forms_nn(
    points: np.ndarray,
    normals: np.ndarray,
    model_path: Path = DEFAULT_MODEL_PATH,
    batch_size: int = 256,
) -> Tuple[np.ndarray, np.ndarray]:
    """Exact pure-NumPy forward pass of the official FundamentalFormPredictor.pkl weights."""
    with open(model_path, "rb") as f:
        ckpt = _PatUnpickler(f).load()
    params = ckpt["params"]
    k_nb = int(ckpt["k_neighbors"])
    n_heads = int(ckpt["n_heads"])
    n_layers = int(ckpt["n_layers"])
    embed_dim = int(ckpt["embed_dim"])
    head_dim = embed_dim // n_heads
    inv_sqrt_d = np.float32(1.0 / np.sqrt(float(head_dim)))

    n_pts = len(points)
    tree = cKDTree(points)
    dists_all, idx_all = tree.query(points, k=min(k_nb, n_pts), workers=-1)
    h_local = np.mean(dists_all[:, 1:], axis=1).astype(np.float32)

    coeffs = np.zeros((n_pts, 6), dtype=np.float64)
    ie = params["input_encoder"]["mlp"]["layers"]
    ie_w = _get_arr(ie[0]["kernel"])
    ie_b = _get_arr(ie[0]["bias"])
    head_w = _get_arr(params["mlp"]["layers"][0]["kernel"])
    head_b = _get_arr(params["mlp"]["layers"][0]["bias"])

    for start in range(0, n_pts, batch_size):
        end = min(start + batch_size, n_pts)
        idx = idx_all[start:end]
        pts_b = points[idx].astype(np.float32)
        nrm_b = normals[idx].astype(np.float32)

        n_hat = nrm_b / np.maximum(np.linalg.norm(nrm_b, axis=-1, keepdims=True), 1e-10)
        c_n = n_hat[:, 0:1, :]
        scale = np.maximum(
            np.median(np.linalg.norm(pts_b - pts_b[:, 0:1, :], axis=-1), axis=-1),
            1e-6,
        ).astype(np.float32)
        norm_pts = pts_b / scale[:, None, None]
        s_hat, t_hat = orthonormal_basis(c_n)
        d_n = norm_pts - norm_pts[:, 0:1, :]

        feat = np.concatenate(
            [
                np.sum(d_n * s_hat, axis=-1, keepdims=True),
                np.sum(d_n * t_hat, axis=-1, keepdims=True),
                np.sum(d_n * c_n, axis=-1, keepdims=True),
                np.sum(n_hat * s_hat, axis=-1, keepdims=True),
                np.sum(n_hat * t_hat, axis=-1, keepdims=True),
                np.sum(n_hat * c_n, axis=-1, keepdims=True),
            ],
            axis=-1,
        ).astype(np.float32)

        x = _layernorm(feat @ ie_w + ie_b, ie[1])
        B, K, D = x.shape

        for li in range(n_layers):
            blk = params["blocks"][li]
            h = _layernorm(x, blk["norm1"])
            att = blk["attention"]
            q = ((h @ _get_arr(att["query"]["kernel"]).reshape(D, D)).reshape(B, K, n_heads, head_dim) + _get_arr(att["query"]["bias"])).transpose(0, 2, 1, 3)
            k = ((h @ _get_arr(att["key"]["kernel"]).reshape(D, D)).reshape(B, K, n_heads, head_dim) + _get_arr(att["key"]["bias"])).transpose(0, 2, 3, 1)
            v = ((h @ _get_arr(att["value"]["kernel"]).reshape(D, D)).reshape(B, K, n_heads, head_dim) + _get_arr(att["value"]["bias"])).transpose(0, 2, 1, 3)
            ctx = np.matmul(_softmax(np.matmul(q, k) * inv_sqrt_d), v).transpose(0, 2, 1, 3).reshape(B, K, D)
            x = x + (ctx @ _get_arr(att["out"]["kernel"]).reshape(D, D) + _get_arr(att["out"]["bias"]))

            h2 = _layernorm(x, blk["norm2"])
            ffn = blk["ffn"]["layers"]
            ff = _gelu(h2 @ _get_arr(ffn[0]["kernel"]) + _get_arr(ffn[0]["bias"]))
            x = x + (ff @ _get_arr(ffn[3]["kernel"]) + _get_arr(ffn[3]["bias"]))

        x = _layernorm(x, params["final_norm"])[:, 0, :]
        c = x @ head_w + head_b
        coeffs[start:end] = np.stack(
            [c[:, 0] * scale, c[:, 1], c[:, 2], c[:, 3] / scale, c[:, 4] / scale, c[:, 5] / scale],
            axis=-1,
        )

    return coeffs, h_local


# ---------------------------------------------------------------------------
# Torus Primitive Fitting from Fundamental Forms
# ---------------------------------------------------------------------------

def fit_tori_from_forms(
    points: np.ndarray,
    normals: np.ndarray,
    coeffs: np.ndarray,
) -> Tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Fit osculating tori (centers, axes, R, r_signed, kappa_max) from 6 polynomial coeffs."""
    pts = points.astype(np.float64)
    nrms = normals.astype(np.float64)
    nrms = nrms / np.maximum(np.linalg.norm(nrms, axis=-1, keepdims=True), 1e-12)
    s_hat, t_hat = orthonormal_basis(nrms)

    a00 = coeffs[:, 0]
    a01 = coeffs[:, 1]
    a10 = coeffs[:, 2]
    a11 = coeffs[:, 3]
    a02 = coeffs[:, 4]
    a20 = coeffs[:, 5]

    A = np.sqrt(1.0 + a01 * a01 + a10 * a10)
    v1 = a20 * a01 * a01 - a02 * a10 * a10 - a02 + a20
    v2 = a11 * (a10 * a10 + 1.0) - 2.0 * a01 * a10 * a20
    term = a02 * (a10 * a10 + 1.0) - a01 * a10 * a11 + a20 * (a01 * a01 + 1.0)
    disc = np.sqrt(np.maximum((1.0 + a01 * a01 + a10 * a10) * (a11 * a11 - 4.0 * a02 * a20) + term * term, 1e-12))

    ev_pos_0 = v1 + disc
    ev_pos_0 = np.where(ev_pos_0 >= 0.0, np.maximum(ev_pos_0, 1e-10), np.minimum(ev_pos_0, -1e-10))
    ev_pos = np.stack([ev_pos_0, v2], axis=-1)
    ev_pos /= np.maximum(np.linalg.norm(ev_pos, axis=-1, keepdims=True), 1e-12)

    ev_neg_1 = v2
    ev_neg_1 = np.where(ev_neg_1 >= 0.0, np.maximum(ev_neg_1, 1e-10), np.minimum(ev_neg_1, -1e-10))
    ev_neg = np.stack([v1 - disc, ev_neg_1], axis=-1)
    ev_neg /= np.maximum(np.linalg.norm(ev_neg, axis=-1, keepdims=True), 1e-12)

    dQds = s_hat + a10[:, None] * nrms
    dQdt = t_hat + a01[:, None] * nrms
    v_pos = ev_pos[:, 0:1] * dQds + ev_pos[:, 1:2] * dQdt
    v_neg = ev_neg[:, 0:1] * dQds + ev_neg[:, 1:2] * dQdt
    fitted_n = (nrms - a10[:, None] * s_hat - a01[:, None] * t_hat) / A[:, None]
    fitted_n /= np.maximum(np.linalg.norm(fitted_n, axis=-1, keepdims=True), 1e-12)

    I00 = 1.0 + a10 * a10
    I01 = a10 * a01
    I11 = 1.0 + a01 * a01
    II00 = 2.0 * a20 / A
    II01 = a11 / A
    II11 = 2.0 * a02 / A

    def rayleigh(ev: np.ndarray) -> np.ndarray:
        num = ev[:, 0] ** 2 * II00 + 2.0 * ev[:, 0] * ev[:, 1] * II01 + ev[:, 1] ** 2 * II11
        den = ev[:, 0] ** 2 * I00 + 2.0 * ev[:, 0] * ev[:, 1] * I01 + ev[:, 1] ** 2 * I11
        den = np.where(den >= 0.0, np.maximum(den, 1e-10), np.minimum(den, -1e-10))
        return num / den

    kp = rayleigh(ev_pos)
    kn = rayleigh(ev_neg)
    use_pos = np.abs(kp) < np.abs(kn)
    k_min = np.where(use_pos, kp, kn)
    k_max = np.where(use_pos, kn, kp)
    v_min = np.where(use_pos[:, None], v_pos, v_neg)
    v_min /= np.maximum(np.linalg.norm(v_min, axis=-1, keepdims=True), 1e-12)

    min_k = 1.0 / MAX_TORUS_RADIUS
    k_max_safe = np.where(k_max >= 0.0, np.maximum(k_max, min_k), np.minimum(k_max, -min_k))
    k_min_safe = np.where(k_min >= 0.0, np.maximum(k_min, min_k), np.minimum(k_min, -min_k))
    # Guarantee |k_min_safe| <= |k_max_safe| so R >= 0
    k_max_safe = np.where(
        np.abs(k_max_safe) < np.abs(k_min_safe),
        np.sign(k_max_safe) * np.abs(k_min_safe),
        k_max_safe,
    )

    r = 1.0 / np.abs(k_max_safe)
    R = 1.0 / np.abs(k_min_safe) - np.sign(k_max_safe * k_min_safe) * r
    R = np.maximum(R, 0.0)
    s = np.where(k_max_safe < 0.0, 1.0, -1.0)

    # Exact center of osculating minor/major circle along principal normal:
    # p_i + a00 * n_i + (1.0 / kappa_min) * normal handles all 4 curvature sign combinations cleanly.
    centers = pts + a00[:, None] * nrms + (1.0 / k_min_safe)[:, None] * fitted_n
    axis = np.cross(fitted_n, v_min)
    axis /= np.maximum(np.linalg.norm(axis, axis=-1, keepdims=True), 1e-12)

    return (
        centers.astype(np.float32),
        axis.astype(np.float32),
        R.astype(np.float32),
        (s * r).astype(np.float32),
        k_max_safe.astype(np.float32),
    )


# ---------------------------------------------------------------------------
# 30-bit Morton Sorting + Flat Linear BVH Builder
# ---------------------------------------------------------------------------

