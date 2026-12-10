# -*- coding: utf-8 -*-
"""按 IP 口径重写体素参考实现（5 等分时间片 + Q12 线性拆分），并先用 case_1 金标校准"""
import numpy as np, sys, os
sys.path.insert(0, 'model')
from event2d_io import read_records, unpack_records

OUT_H, OUT_W, BINS = 600, 800, 5
Q12 = 4096


def rint_half_even_div(a, b):
    """round_half_even(a/b)，a、b 为 int64 数组"""
    q = a // b
    r = a - q * b
    two_r = 2 * r
    add = (two_r > b) | ((two_r == b) & (q & 1 == 1))
    return q + add.astype(np.int64)


def voxel_ref(x, y, p01, t, t0, T_us):
    """x,y 已是 ROI 归一化坐标（0..799 / 0..599）"""
    dt = t.astype(np.int64) - np.int64(t0)
    u = rint_half_even_div(dt * (BINS - 1) * Q12, np.int64(T_us))
    bin_l = (u >> 12).astype(np.int64)
    w_r = (u & (Q12 - 1)).astype(np.int64)
    w_l = Q12 - w_r
    sign = np.where(p01 != 0, 1, -1).astype(np.int64)

    vox = np.zeros((OUT_H, OUT_W, BINS), dtype=np.int64)
    ok = (x >= 0) & (x < OUT_W) & (y >= 0) & (y < OUT_H) & (bin_l >= 0) & (bin_l < BINS)
    np.add.at(vox, (y[ok], x[ok], bin_l[ok]), sign[ok] * w_l[ok])
    ok2 = ok & ((bin_l + 1) < BINS) & (w_r != 0)
    np.add.at(vox, (y[ok2], x[ok2], bin_l[ok2] + 1), sign[ok2] * w_r[ok2])
    return vox


def load(path, n, t0, t1, x0=240, y0=60, W=800, H=600):
    rec = read_records(path)[:n]
    x, y, p01, t = unpack_records(rec)
    m = (t >= t0) & (t < t1) & (x >= x0) & (x < x0 + W) & (y >= y0) & (y < y0 + H)
    return voxel_ref(x[m].astype(np.int64) - x0, y[m].astype(np.int64) - y0, p01[m], t[m], t0, 10000), int(m.sum())


if __name__ == '__main__':
    # 先用 case_1 校准（板上已验证：ABSMAX=45,175,851、金标逐字节一致）
    v1, a1 = load('out_golden_real/frame_w0/events_event2d.bin', 97508, 2786335, 2796335)
    g1 = np.fromfile('out_golden_real/frame_w0/voxel_q12_hwc.bin', dtype='<i4').reshape(OUT_H, OUT_W, BINS)
    print('case_1 参考实现: ACC=%d ABSMAX=%d 非零=%d' % (a1, int(np.abs(v1).max()), int((v1 != 0).sum())))
    print('case_1 金标    : ABSMAX=%d 非零=%d' % (int(np.abs(g1.astype(np.int64)).max()), int((g1 != 0).sum())))
    print('case_1 逐字节一致:', np.array_equal(v1.astype(np.int32), g1))

    v2, a2 = load('out_golden_real/frame_w1/events_event2d.bin', 97532, 2796335, 2806335)
    print('case_2 参考实现: ACC=%d ABSMAX=%d 非零=%d  (IP 实测 ACC=270 ABSMAX=988750)'
          % (a2, int(np.abs(v2).max()), int((v2 != 0).sum())))
