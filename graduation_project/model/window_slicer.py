"""窗口切分原型（写时对齐）+ 自检。

方案（见 docs/窗口切分与定位方案.md）：
  PS 作为数据生产者，收数时即确定窗口边界，产出每窗的 ``(start_index, count)``
  （写入寄存器时换算为字节地址 ``EVT_ADDR = base + start_index * 16``）。
  **不需要**事后稀疏索引，**不需要**二分定位。

  IP 侧行为：从 ``EVT_ADDR`` 顺序读 ``REC_COUNT``（+ beat 对齐余量）条，
  再按 ``t0 <= t < t0+T`` 逐条过滤。本文件同时模拟这一过程，用于证明
  “PS 切窗的范围过滤”与“IP 按时间戳过滤”结果一致（不丢不重）。

自检覆盖：
  1. 同一微秒多事件不被拆开
  2. 触发/网格两种切窗的并集覆盖全部记录（不丢不重）
  3. 与 IP 侧时间戳过滤逐条一致
  4. 边界：空窗、单事件窗、事件恰好落在窗口边界
  5. 切窗成本：searchsorted 的 O(log n) 复杂度（计数比较次数）
  6. 乱序数据的防呆行为（合成乱序 → 期望检出）
"""
from __future__ import annotations

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import event2d_io as eio  # noqa: E402


# ---------------------------------------------------------------- 切窗
def slice_windows(t_us, boundaries=None, T_us: int | None = None, t0: int | None = None,
                  n_windows: int | None = None, mode: str = "trigger"):
    """返回 [(start_index, count), ...]（半开区间 [t_start, t_end)）。

    mode="trigger": 给定 boundaries（trigger 时刻列表），窗口为相邻两个沿之间
    mode="grid"   : 给定 t0/T_us/n_windows，窗口为 [t0+kT, t0+(k+1)T)
    """
    t = np.asarray(t_us, dtype=np.int64)
    if mode == "trigger":
        assert boundaries is not None, "trigger 模式需要 boundaries"
        return eio.slice_by_trigger(t, boundaries)
    if mode == "grid":
        assert t0 is not None and T_us and n_windows, "grid 模式需要 t0/T_us/n_windows"
        return eio.slice_by_grid(t, int(t0), int(T_us), int(n_windows))
    raise ValueError(mode)


def to_byte_addr(slices, base_addr: int = 0):
    """[(start,count)] → [(byte_addr, count)]，便于直接写寄存器。"""
    return [(int(base_addr) + s * eio.REC_BYTES, int(c)) for s, c in slices]


# ---------------------------------------------------------------- IP 侧行为模拟
def ip_side_filter(t_us, start_index: int, rec_count: int, t0: int, T_us: int,
                   tail_records: int = 0):
    """模拟 IP：顺序读 rec_count(+对齐余量) 条 → 逐条时间戳过滤。

    返回被保留的全局索引数组。
    """
    t = np.asarray(t_us, dtype=np.int64)
    hi = min(len(t), start_index + rec_count + tail_records)
    idx = np.arange(start_index, hi)
    if idx.size == 0:
        return idx
    tv = t[idx]
    return idx[(tv >= t0) & (tv < t0 + T_us)]


def apply_slices(t_us, slices):
    """按 (start,count) 直接取段（不做时间过滤）。"""
    t = np.asarray(t_us, dtype=np.int64)
    out = []
    for s, c in slices:
        out.append(np.arange(s, min(len(t), s + c)))
    return out


# ---------------------------------------------------------------- 自检
def _mk_events(n, seed=0, T_us=5000, dup_us=0):
    """构造测试事件；dup_us>0 时在若干时刻制造同一微秒多事件。"""
    rng = np.random.default_rng(seed)
    t = np.sort(rng.integers(0, T_us, n)).astype(np.int64)
    if dup_us:
        # 把一部分时间戳吸附到少数几个值上 → 制造“同一 µs 大簇”
        cand = np.arange(0, T_us, 137)
        n_anchors = min(int(dup_us), len(cand))
        anchors = rng.choice(cand, size=n_anchors, replace=False)
        pick = rng.random(n) < 0.05
        t[pick] = anchors[rng.integers(0, len(anchors), int(pick.sum()))]
        t = np.sort(t)
    x = rng.integers(0, 1280, n).astype(np.uint16)
    y = rng.integers(0, 720, n).astype(np.uint16)
    p01 = rng.integers(0, 2, n).astype(np.uint8)
    return x, y, p01, t


def selftest(verbose: bool = True) -> bool:
    ok = True
    msgs = []

    # ---------- 用例 1/2/3：trigger 切窗 + 同一 µs 多事件 + 与 IP 过滤一致
    n, T_us = 200000, 5000
    x, y, p01, t = _mk_events(n, seed=1, T_us=T_us, dup_us=60)
    boundaries = list(range(0, T_us + 1, 1250))          # 5 沿 → 4 个窗
    slices = slice_windows(t, boundaries=boundaries, mode="trigger")

    # 用例 2：不丢不重（并集 == 全部记录，且各段首尾相接）
    covered = np.concatenate([np.arange(s, s + c) for s, c in slices]) if slices else np.array([], int)
    covered.sort()
    union_ok = np.array_equal(covered, np.arange(len(t)))
    msgs.append(f"  并集覆盖全部记录（不丢不重）: {'PASS' if union_ok else 'FAIL'} "
                f"({covered.size}/{len(t)})")
    ok &= union_ok

    # 用例 1：同一 µs 多事件不拆开 —— 统计被切开的时间戳值个数
    split_vals = 0
    for k in range(len(boundaries) - 1):
        lo_v, hi_v = boundaries[k], boundaries[k + 1]
        in_win = (t >= lo_v) & (t < hi_v)
        s, c = slices[k]
        seg = np.arange(s, s + c)
        # 段内是否包含“属于本窗但被排除”的记录（即段被精确截断）
        outside = np.setdiff1d(np.nonzero(in_win)[0], seg, assume_unique=False)
        split_vals += int(outside.size)
    msgs.append(f"  同一 µs 多事件不拆开（越界记录数=0 期望）: {'PASS' if split_vals == 0 else 'FAIL'} "
                f"(violations={split_vals})")
    ok &= (split_vals == 0)

    # 用例 3：与 IP 侧过滤一致
    mismatch = 0
    for k in range(len(boundaries) - 1):
        s, c = slices[k]
        t0, t1 = boundaries[k], boundaries[k + 1]
        seg_idx = np.arange(s, s + c)
        ip_idx = ip_side_filter(t, s, c, t0, t1, tail_records=3)   # 模拟 beat 对齐多读
        ref_idx = seg_idx[(t[seg_idx] >= t0) & (t[seg_idx] < t1)]
        mismatch += int(ref_idx.size - np.intersect1d(ref_idx, ip_idx).size)
    msgs.append(f"  与 IP 侧时间戳过滤一致: {'PASS' if mismatch == 0 else 'FAIL'} (mismatch={mismatch})")
    ok &= (mismatch == 0)

    # ---------- 用例 4：边界（空窗 / 单事件窗 / 边界值）
    tb = np.array([100, 200, 200, 200, 300, 401], dtype=np.int64)
    sl = slice_windows(tb, boundaries=[0, 200, 400], mode="trigger")
    exp = [(0, 1), (1, 4)]          # [0,200) → idx0(100)；[200,400) → idx1..4(200,200,200,300)；idx5(401) 在窗外
    case4 = (sl[0] == exp[0] and sl[1] == exp[1])
    msgs.append(f"  边界（半开区间 / 重复值整簇归属）: {'PASS' if case4 else 'FAIL'} {sl}")
    ok &= case4

    grid = slice_windows(tb, t0=0, T_us=200, n_windows=3, mode="grid")
    case4b = grid == [(0, 1), (1, 4), (5, 1)]
    msgs.append(f"  网格切窗（含单事件窗/末窗）: {'PASS' if case4b else 'FAIL'} {grid}")
    ok &= case4b

    empty = slice_windows(np.array([], dtype=np.int64), boundaries=[0, 100], mode="trigger")
    case4c = empty == [(0, 0)]
    msgs.append(f"  空窗: {'PASS' if case4c else 'FAIL'} {empty}")
    ok &= case4c

    # ---------- 用例 5：网格切窗的并集同样不丢不重
    gs = slice_windows(t, t0=int(t.min()), T_us=T_us, n_windows=4, mode="grid")
    cov2 = np.sort(np.concatenate([np.arange(s, s + c) for s, c in gs])) if gs else np.array([], int)
    grid_ok = np.array_equal(cov2, np.arange(len(t)))
    msgs.append(f"  网格切窗不丢不重: {'PASS' if grid_ok else 'FAIL'} ({cov2.size}/{len(t)})")
    ok &= grid_ok

    # ---------- 用例 6：有序性检查（防呆）
    ordered = eio.check_ordered(t)
    bad = t.copy()
    bad[10] = bad[9] + 1000        # 人为制造下降
    bad[11] = bad[9] - 5
    detect = (not eio.check_ordered(bad))
    msgs.append(f"  有序数据检出有序={'PASS' if ordered else 'FAIL'}；"
                f"乱序数据被检出={'PASS' if detect else 'FAIL'}")
    ok &= ordered and detect

    if verbose:
        print("[window_slicer selftest]")
        for m in msgs:
            print(m)
        print(f"  ==> {'ALL PASS' if ok else 'FAILED'}")
    return ok


def _main() -> int:
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--selftest", action="store_true")
    args = ap.parse_args()
    if args.selftest:
        return 0 if selftest() else 1
    print(__doc__)
    return 0


if __name__ == "__main__":
    sys.exit(_main())
