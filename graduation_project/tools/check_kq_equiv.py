#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""
check_kq_equiv.py —— 量化/归一化实现的**逐位等价性**穷举验证（防回归）

背景（2026-10-19）：
  · 旧 `SYNTH_KQ_ONLY` 用 K = floor(2^32/M) 直接乘，不校正 ⇒ M 大时（4K 窗 M≈4.5e7，K 只有 95）
    |Δq| 可达 1.34 LSB，真实数据每 2.4 M 元素差 1~4 字节；legacy 分支用算术右移（向 −∞）
    与 div_trunc（向零）在负值上系统性差 1。
  · 现实现：`quant_core` = K = floor(2^38/M) 倒数乘法 + **一次余数校正**（+ 精确的
    tie_even / legacy 舍入，legacy 负值按 trunc 语义）；`q12_weight` = K_Q 常量倒数乘法。
    两者做成仿真/综合**同一份代码**，本脚本负责证明它们与精确公式逐位一致。

用法：
    python tools/check_kq_equiv.py                  # 穷举：真实 absmax + 边界 M（全部 V）
    python tools/check_kq_equiv.py 10236 45000000   # 指定 M
    python tools/check_kq_equiv.py --data out_golden_real/frame_w0/voxel_q12_hwc.bin \
                                   out_golden_real/frame_w0/event_int8_hwc.bin
"""
import sys

import numpy as np

CHUNK = 2_000_000
# 真实 6 窗的 ABSMAX（msim/mx_C_*.log）+ 720P 合成窗 + 边界值
DEFAULT_MS = [10236, 45175851, 45212976, 45073325, 26893630, 26893880, 26651694,
              1, 2, 3, 7, 127, 128, 255, 1000000, 2147483647]
Q12_B = 28
Q12_KQ = {10000: 439804651, 5000: 879609302}


# ---------------------------------------------------------------- 参考（精确公式）
def ref_quant(V, M, legacy):
    """round_half_even(127V/M) / legacy trunc(127V/M + 0.5) 向零 —— 与 RTL 精确路径同口径"""
    V = np.asarray(V, dtype=np.int64)
    neg = V < 0
    if legacy:
        n2 = 2 * 127 * V + M                     # trunc((2*127V+M)/(2M))，向零
        q = np.abs(n2) // (2 * M)
        q = np.where(n2 < 0, -q, q)
    else:
        a = np.abs(127 * V)
        q = a // M
        r = a - q * M
        two = 2 * r
        q = q + ((two > M) | ((two == M) & (q % 2 == 1))).astype(np.int64)
        q = np.where(neg, -q, q)
    return np.clip(q, -128, 127)


def rtl_quant(V, M, legacy):
    """quant_core 现实现：K=floor(2^38/M) 倒数乘法 + 一次余数校正 + 精确舍入"""
    V = np.asarray(V, dtype=np.int64)
    neg = V < 0
    K = (1 << 38) // M
    a = np.abs(127 * V)
    qf = (a * K) >> 38
    rm = a - qf * M
    corr = rm >= M
    qf = qf + corr.astype(np.int64)
    rm = rm - np.where(corr, M, 0)
    r2 = rm << 1
    if legacy:
        qmag = np.where(neg,
                        np.where((qf == 0) & (r2 <= M), 0, qf - (r2 < M).astype(np.int64)),
                        qf + (r2 >= M).astype(np.int64))
    else:
        qmag = qf + ((r2 > M) | ((r2 == M) & (qf % 2 == 1))).astype(np.int64)
    q = np.where(neg, -qmag, qmag)
    return np.clip(q, -128, 127)


def ref_q12(dt, T):
    """round_half_even(dt*16384/T)"""
    num = np.asarray(dt, dtype=np.int64) * 16384
    q = num // T
    r = num - q * T
    two = 2 * r
    return q + ((two > T) | ((two == T) & (q % 2 == 1))).astype(np.int64)


def rtl_q12(dt, T):
    """q12_weight 现实现：K_Q 常量倒数乘法（B=28）"""
    KQ = Q12_KQ[T]
    return (np.asarray(dt, dtype=np.int64) * KQ + (1 << (Q12_B - 1))) >> Q12_B


# ---------------------------------------------------------------- 穷举模式
def _cmp(V, M, s):
    for legacy, key in ((False, "te_d"), (True, "lg_d")):
        d = np.abs(rtl_quant(V, M, legacy) - ref_quant(V, M, legacy))
        s[key] += int(np.count_nonzero(d))
        s["max"] = max(s["max"], int(d.max(initial=0)))
    s["n"] += V.size


def check_M(M):
    """|V| ≤ 5e7 全枚举；更大的 M 用"舍入边界候选 + 随机采样"（穷举 4 G 点没必要）"""
    K = (1 << 38) // M
    s = {"n": 0, "te_d": 0, "lg_d": 0, "max": 0}
    if 2 * M + 1 <= 100_000_000:
        for lo in range(-M, M + 1, CHUNK):
            _cmp(np.arange(lo, min(lo + CHUNK - 1, M) + 1, dtype=np.int64), M, s)
        return K, s

    # 候选：127V/M ≈ n 或 n+0.5 的 V（舍入边界附近最容易出差异）+ 均匀随机
    n = np.arange(0, 129, dtype=np.int64)
    cand = np.concatenate([(M * n) // 127, (M * (2 * n + 1)) // 254])
    cand = np.unique(cand[:, None] + np.arange(-3, 4, dtype=np.int64)[None, :]).ravel()
    cand = cand[(cand >= 0) & (cand <= M)]
    rng = np.random.default_rng(20261019)
    rnd = rng.integers(0, M, size=1_000_000, dtype=np.int64)
    pool = np.unique(np.concatenate([cand, rnd]))
    _cmp(np.concatenate([pool, -pool]), M, s)
    s["sampled"] = True
    return K, s


def main():
    if len(sys.argv) > 2 and sys.argv[1] == "--data":
        voxel, int8 = sys.argv[2], sys.argv[3]
        V = np.fromfile(voxel, dtype=np.int32).astype(np.int64)
        M = int(np.abs(V).max())
        gold = np.fromfile(int8, dtype=np.int8).astype(np.int64)
        print(f"\n[数据级] {voxel}\n  元素 {V.size:,}  ABSMAX(M) {M:,}  K=2^38/M {(1<<38)//M}")
        for legacy in (False, True):
            tag = "legacy" if legacy else "tie_even"
            r = ref_quant(V, M, legacy)
            n = rtl_quant(V, M, legacy)
            gn = int(np.count_nonzero(r != gold)) if gold.size == V.size else -1
            print(f"  [{tag:8s}] 现实现 vs 精确公式差异 {int(np.count_nonzero(n != r)):,}"
                  f"   （自检：精确公式 vs 金标不一致 {gn}）")
        return 0

    Ms = [int(x) for x in sys.argv[1:]] or DEFAULT_MS
    print("=== quant_core：现实现(K38+余数校正) vs 精确公式，穷举 V ∈ [-M, M] ===")
    print(f"{'M':>12} {'K=2^38/M':>10} {'样本':>12} {'tie_even 差异':>13} {'legacy 差异':>12} {'max|Δ|':>7}")
    bad = 0
    for M in Ms:
        K, s = check_M(M)
        bad += s["te_d"] + s["lg_d"]
        note = " *采样" if s.get("sampled") else ""
        print(f"{M:>12} {K:>10} {s['n']:>12} {s['te_d']:>13} {s['lg_d']:>12} {s['max']:>7}{note}")
    print("=== q12_weight：K_Q 倒数乘法 vs round_half_even，穷举 dt ∈ [0, T] ===")
    for T in (10000, 5000):
        dt = np.arange(0, T + 1, dtype=np.int64)
        d = int(np.count_nonzero(rtl_q12(dt, T) != ref_q12(dt, T)))
        bad += d
        print(f"  T={T:<6} dt 数 {dt.size:<6} 差异 {d}")
    print("=== 结论：" + ("全部逐位一致 ✓" if bad == 0 else f"存在 {bad} 处差异 ✗") + " ===")
    return 0 if bad == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
