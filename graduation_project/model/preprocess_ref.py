"""行为参考模型：事件 → 五通道 Q12 体素 → 全局 absmax → int8；LDR 无 gamma 重排。

与硬件口径一一对应（见 docs/架构设计规格书.md §5.4）：

* 权重 Q12（4096 = 1.0）：``u_Q12 = round_half_even((t - t0) * 4 * 4096 / T)``，
  节点 ``c_L = u_Q12 >> 12``、``c_R = c_L + 1``，权重 ``w_R = u_Q12 & 0xFFF``、``w_L = 4096 - w_R``
  （两种模式：``q12`` 为硬件口径；``float`` 复刻 demo/events2voxel.py 的浮点路径，用于与既有 golden 对齐）
* 累加：int32，按事件顺序；越界饱和并置标志
* 归一化：``M = max|V|``（整个体素，非逐通道）；``M = 0`` 输出全零
* 量化：``q = round_half_even(127 * V / M)``，``clip[-128, 127]``；``legacy`` 模式为 ``trunc(127*V/M + 0.5)``
* LDR：无 gamma、无 resize，仅中心 ROI 裁剪 + 颜色顺序重排
"""
from __future__ import annotations

import numpy as np

Q12 = 4096
NUM_BINS = 5
OUT_HW = (600, 800)
INT32_MIN, INT32_MAX = -(2 ** 31), 2 ** 31 - 1
ROI_DEFAULT = (240, 60, 800, 600)


# ---------------------------------------------------------------- 整数舍入
def rint_div_half_even(num, den: int):
    """向量化 ``round_half_even(num / den)``，den > 0，输入可为负。"""
    num = np.asarray(num, dtype=np.int64)
    den = int(den)
    sign = np.where(num < 0, -1, 1)
    a = np.abs(num)
    q, r = np.divmod(a, den)
    twice = 2 * r
    inc = (twice > den) | ((twice == den) & (q % 2 == 1))
    return (sign * (q + inc)).astype(np.int64)


def trunc_div(a, b: int):
    """C 语义的向零截断除法（b > 0）。"""
    a = np.asarray(a, dtype=np.int64)
    sign = np.where(a < 0, -1, 1)
    return (sign * (np.abs(a) // int(b))).astype(np.int64)


# ---------------------------------------------------------------- 体素化
def events_to_voxel_q12(x, y, p01, t_us, t0: int, T_us: int,
                        num_bins: int = NUM_BINS, hw=OUT_HW,
                        roi=ROI_DEFAULT, weight_mode: str = "q12"):
    """事件 → Q12 int32 体素（返回 CHW 视图 + 溢出标志）。

    weight_mode:
      * ``"q12"``   —— 硬件口径：先把时间位置四舍五入到 Q12 再取节点与权重
      * ``"float"`` —— 复刻 demo/events2voxel.py：``w_r = rint(frac * 4096)``
    两者的数值结果在绝大多数情况下相同（差异只在边界附近，见 docs/测试用例）。
    """
    h, w = hw
    x = np.asarray(x); y = np.asarray(y)
    t_arr = np.asarray(t_us)
    p01 = np.asarray(p01)

    # ---- 窗口 + ROI 过滤（半开区间 [t0, t0+T)，与 events2voxel.py 及硬件口径一致）
    x0, y0, rw, rh = roi
    keep = (x >= x0) & (x < x0 + rw) & (y >= y0) & (y < y0 + rh) & \
           (t_arr >= int(t0)) & (t_arr < int(t0) + int(T_us))
    xc = x[keep].astype(np.int64) - x0
    yc = y[keep].astype(np.int64) - y0
    pc = np.where(p01[keep] > 0, np.int64(1), np.int64(-1))   # 0/1 → -1/+1

    if weight_mode == "q12":
        tc = t_arr.astype(np.int64)[keep]           # 硬件时间戳为整数微秒
        dt = tc - int(t0)
        u_q12 = rint_div_half_even(dt * (num_bins - 1) * Q12, int(T_us))
        bin_l = u_q12 >> 12
        w_r = u_q12 & (Q12 - 1)
    elif weight_mode == "float":
        tc = t_arr.astype(np.float64)[keep]         # 复刻 demo/events2voxel.py 的浮点时间戳路径
        tn = (num_bins - 1) * (tc - float(t0)) / float(T_us)
        bin_l = np.floor(tn).astype(np.int64)
        w_r = np.rint((tn - bin_l) * Q12).astype(np.int64)
    else:
        raise ValueError(f"unknown weight_mode: {weight_mode}")
    w_l = Q12 - w_r

    vox64 = np.zeros((num_bins, h, w), dtype=np.int64)
    for bins, ws in ((bin_l, w_l), (bin_l + 1, w_r)):
        v = (bins >= 0) & (bins < num_bins)
        np.add.at(vox64, (bins[v], yc[v], xc[v]), pc[v] * ws[v])

    sat = bool((vox64 > INT32_MAX).any() or (vox64 < INT32_MIN).any())
    vox = np.clip(vox64, INT32_MIN, INT32_MAX).astype(np.int32)
    return vox, sat


# ---------------------------------------------------------------- 归一化 + 量化
def absmax(vox: np.ndarray) -> int:
    """全局 absmax（int32 域，与硬件整数扫描一致）。"""
    return int(np.abs(vox.astype(np.int64)).max()) if vox.size else 0


def quantize_int8(vox: np.ndarray, mode: str = "tie_even"):
    """Q12 int32 体素 → int8 量化码。

    tie_even: ``round_half_even(127 * V / M)``  （硬件默认，FLAGS.bit3 = 0）
    legacy  : ``trunc(127 * V / M + 0.5)`` 向零截断（FLAGS.bit3 = 1，对负值有偏置）
    """
    m = absmax(vox)
    if m == 0:
        return np.zeros(vox.shape, dtype=np.int8), 0
    v64 = vox.astype(np.int64)
    if mode == "tie_even":
        q = rint_div_half_even(127 * v64, m)
    elif mode == "legacy":
        # trunc(127V/M + 0.5) == trunc_div(2*127V + M, 2M)
        q = trunc_div(2 * 127 * v64 + m, 2 * m)
    else:
        raise ValueError(f"unknown mode: {mode}")
    q = np.clip(q, -128, 127).astype(np.int8)
    return q, m


def chw_to_hwc(vox: np.ndarray) -> np.ndarray:
    return np.ascontiguousarray(np.transpose(vox, (1, 2, 0)))


# ---------------------------------------------------------------- LDR
def ldr_prepare(rgb_hwc: np.ndarray, roi=ROI_DEFAULT, bgr_in: bool = True) -> np.ndarray:
    """APS 帧 → LDR 张量（无 gamma，仅中心 ROI 裁剪 + 颜色顺序重排 + uint8）。"""
    x0, y0, w, h = roi
    src = np.asarray(rgb_hwc)
    crop = src[y0:y0 + h, x0:x0 + w, :]
    if bgr_in:
        crop = crop[..., ::-1]                     # BGR → RGB
    return np.ascontiguousarray(crop.astype(np.uint8, copy=False))


# ---------------------------------------------------------------- 便捷入口
def preprocess_one_window(records, t0: int, T_us: int, mode: str = "tie_even",
                          weight_mode: str = "q12"):
    """(N,) Event2D 记录 → (voxel CHW int32, event int8 CHW, M, sat)。"""
    from event2d_io import unpack_records
    x, y, p01, t_us = unpack_records(records)
    vox, sat = events_to_voxel_q12(x, y, p01, t_us, t0, T_us, weight_mode=weight_mode)
    ev8, m = quantize_int8(vox, mode=mode)
    return vox, ev8, m, sat
