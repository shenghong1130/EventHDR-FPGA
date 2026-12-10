"""Event2D 16 字节记录的读写、合成与 ROI 裁剪。

记录布局（与 SDK 解码后一致，小端、16 B 对齐）::

    offset  0 : x        uint16
    offset  2 : y        uint16
    offset  4 : polarity uint8   (0 = 负, 1 = 正)
    offset  5 : pad      3 bytes (填充，解析时忽略)
    offset  8 : t        uint64  微秒

用途：为行为参考模型 / golden 生成 / RTL 仿真激励提供统一的记录级 I/O。
"""
from __future__ import annotations

import numpy as np

REC_DTYPE = np.dtype([
    ("x", "<u2"),
    ("y", "<u2"),
    ("p", "u1"),
    ("pad", "V3"),
    ("t", "<u8"),
])
REC_BYTES = 16

assert REC_DTYPE.itemsize == REC_BYTES, REC_DTYPE.itemsize

ROI_DEFAULT = (240, 60, 800, 600)          # (x0, y0, w, h)：1280x720 -> 800x600 中心 ROI
SENSOR_WH = (1280, 720)


# ---------------------------------------------------------------- pack / unpack
def pack_records(x, y, p01, t_us) -> np.ndarray:
    """把并列数组打包成 (N,) 结构化记录数组。"""
    x = np.asarray(x, dtype=np.uint16)
    y = np.asarray(y, dtype=np.uint16)
    p01 = np.asarray(p01, dtype=np.uint8)
    t_us = np.asarray(t_us, dtype=np.uint64)
    n = len(x)
    assert len(y) == n and len(p01) == n and len(t_us) == n, "长度不一致"
    rec = np.zeros(n, dtype=REC_DTYPE)
    rec["x"], rec["y"], rec["p"], rec["t"] = x, y, p01, t_us
    return rec


def unpack_records(rec: np.ndarray):
    """(N,) 记录 → (x, y, p01, t_us) 并列数组。"""
    rec = np.asarray(rec, dtype=REC_DTYPE)
    return (rec["x"].astype(np.uint16), rec["y"].astype(np.uint16),
            rec["p"].astype(np.uint8), rec["t"].astype(np.uint64))


def write_records(path: str, rec: np.ndarray) -> int:
    arr = np.ascontiguousarray(rec, dtype=REC_DTYPE)
    arr.tofile(path)
    return arr.nbytes


def read_records(path: str) -> np.ndarray:
    raw = np.fromfile(path, dtype=np.uint8)
    if raw.size % REC_BYTES:
        raise ValueError(f"记录流长度 {raw.size} 不是 {REC_BYTES} 的整数倍: {path}")
    return raw.view(REC_DTYPE)


# ---------------------------------------------------------------- 合成与裁剪
def synth_events(n: int, seed: int = 0, T_us: float = 10000.0,
                 w: int = 1280, h: int = 720, sorted_t: bool = True):
    """合成一批事件（坐标 0/1 极性 + 微秒时间戳）。

    rng 调用顺序与 `rehdr06_cpu_run/tools/demo_golden_layout.py` 保持一致，
    便于与该工程既有 golden（voxel_q12.bin / event_int8.bin）逐字节比对。
    """
    rng = np.random.default_rng(seed)
    x = rng.integers(0, w, n)
    y = rng.integers(0, h, n)
    t = rng.uniform(0.0, T_us, n)
    if sorted_t:
        t = np.sort(t)
    p01 = rng.integers(0, 2, n).astype(np.uint8)
    t_us = np.rint(t).astype(np.uint64)        # 硬件时间戳为整数微秒
    return x.astype(np.uint16), y.astype(np.uint16), p01, t_us


def roi_mask(x, y, roi=ROI_DEFAULT):
    x0, y0, w, h = roi
    return (x >= x0) & (x < x0 + w) & (y >= y0) & (y < y0 + h)


def crop_xy(x, y, roi=ROI_DEFAULT):
    """返回 ROI 归一化坐标与保留掩码。"""
    x0, y0, _, _ = roi
    keep = roi_mask(x, y, roi)
    return (x[keep].astype(np.int32) - x0), (y[keep].astype(np.int32) - y0), keep


# ---------------------------------------------------------------- 窗口切分（写时对齐）
def slice_by_trigger(t_us: np.ndarray, triggers_us) -> list:
    """按 trigger 沿切窗：返回 [(start_idx, count), ...]（半开 [trig_i, trig_{i+1})）。

    记录需严格有序；同一 µs 的多条记录整体归属同一窗口（不会拆开）。
    """
    t = np.asarray(t_us, dtype=np.int64)
    trig = np.asarray(sorted(int(v) for v in triggers_us), dtype=np.int64)
    out = []
    for i in range(len(trig) - 1):
        lo = int(np.searchsorted(t, trig[i], side="left"))
        hi = int(np.searchsorted(t, trig[i + 1], side="left"))
        out.append((lo, hi - lo))
    return out


def slice_by_grid(t_us: np.ndarray, t0: int, T_us: int, n_windows: int) -> list:
    """按固定时间网格切窗：[t0 + k*T, t0 + (k+1)*T)。"""
    t = np.asarray(t_us, dtype=np.int64)
    out = []
    for k in range(n_windows):
        lo_t, hi_t = t0 + k * T_us, t0 + (k + 1) * T_us
        lo = int(np.searchsorted(t, lo_t, side="left"))
        hi = int(np.searchsorted(t, hi_t, side="left"))
        out.append((lo, hi - lo))
    return out


def check_ordered(t_us: np.ndarray) -> bool:
    t = np.asarray(t_us, dtype=np.int64)
    return bool(np.all(np.diff(t) >= 0))
