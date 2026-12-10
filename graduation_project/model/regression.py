"""边界与口径回归（可立即运行，不依赖仿真器）。

覆盖：
  1. 空窗          → M = 0，输出全零
  2. 单事件窗      → 权重分配与手工计算一致
  3. u 恰为整数    → 只落单节点（另一侧权重为 0）
  4. u = 4（末节点）→ 右侧越界被丢弃，全部落 bin 4
  5. 同址高密度    → int32 饱和路径被检出（sat 标志）
  6. 累加正确性    → 同址 N 次累加值 = N × 4096（Q12）
  7. 舍入开关      → tie_even vs legacy 的差异统计
  8. 权重模式      → q12 vs float 路径差异统计（应极小且只在边界）

用法: python model/regression.py
"""
from __future__ import annotations

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import preprocess_ref as ref  # noqa: E402

Q12 = ref.Q12


def _ev(x, y, p01, t_us):
    return (np.asarray(x, np.uint16), np.asarray(y, np.uint16),
            np.asarray(p01, np.uint8), np.asarray(t_us, np.uint64))


def case_empty():
    x, y, p01, t = _ev([], [], [], [])
    vox, sat = ref.events_to_voxel_q12(x, y, p01, t, 0, 5000)
    ev8, m = ref.quantize_int8(vox)
    ok = (m == 0) and (not vox.any()) and (not ev8.any()) and (not sat)
    return ok, f"M={m} nonzero_vox={int(vox.any())} nonzero_ev8={int(ev8.any())}"


def case_single():
    # t0=0, T=5000 → u = 4*(t)/5000；取 t=2500 → u=2.0 → 全落 bin2，w_l=4096,w_r=0
    x, y, p01, t = _ev([300], [100], [1], [2500])
    vox, _ = ref.events_to_voxel_q12(x, y, p01, t, 0, 5000)
    exp = np.zeros((5, 600, 800), np.int64); exp[2, 100 - 60, 300 - 240] = 4096
    ok = np.array_equal(vox, exp)
    return ok, f"bin2 值={int(vox[2,40,60])}（期望 4096），其他 bin 非零数={int(np.count_nonzero(vox)-1)}"


def case_u_integer():
    # 取 t 使 u 恰为整数（t = k*T/4）；T=5000, k=1 → u=1.0，t=1250
    x, y, p01, t = _ev([300], [100], [1], [1250])
    vox, _ = ref.events_to_voxel_q12(x, y, p01, t, 0, 5000)
    ok = (vox[1, 40, 60] == 4096) and (vox[2, 40, 60] == 0)
    return ok, f"bin1={int(vox[1,40,60])}（期望 4096）, bin2={int(vox[2,40,60])}（期望 0）"


def case_u_last_node():
    # u 接近 4：t = 4999 → u = 3.9992 → 应落 bin3/bin4，且不掉出 5 通道
    x, y, p01, t = _ev([300], [100], [1], [4999])
    vox, _ = ref.events_to_voxel_q12(x, y, p01, t, 0, 5000)
    tot = int(vox[:, 40, 60].sum())
    ok = (tot == 4096) and (vox[4, 40, 60] > 0)
    return ok, f"总量={tot}（期望 4096）, bin4={int(vox[4,40,60])}"


def case_saturate():
    # 600,000 个同址同 bin 事件（+1，权重 4096）→ 累加 600000*4096 = 2.4576e9 > int32 max
    n = 600_000
    x = np.full(n, 300, np.uint16)
    y = np.full(n, 100, np.uint16)
    p01 = np.ones(n, np.uint8)
    t = np.full(n, 1250, np.uint64)          # u = 1.0 → 全落 bin1 权重 4096
    vox, sat = ref.events_to_voxel_q12(x, y, p01, t, 0, 5000)
    v = int(vox[1, 40, 60])
    ok = sat and (v == 2**31 - 1)
    return ok, f"sat={sat}, bin1={v}（期望饱和到 {2**31-1}）"


def case_accum():
    n = 1000
    x = np.full(n, 300, np.uint16); y = np.full(n, 100, np.uint16)
    p01 = np.ones(n, np.uint8);     t = np.full(n, 1250, np.uint64)
    vox, sat = ref.events_to_voxel_q12(x, y, p01, t, 0, 5000)
    v = int(vox[1, 40, 60])
    ok = (v == n * Q12) and (not sat)
    return ok, f"bin1={v}（期望 {n*Q12}）"


def case_rounding_switch():
    from event2d_io import synth_events
    x, y, p01, t = synth_events(200_000, seed=7, T_us=5000)
    vox, _ = ref.events_to_voxel_q12(x, y, p01, t, int(t.min()), 5000)
    a, m = ref.quantize_int8(vox, "tie_even")
    b, _ = ref.quantize_int8(vox, "legacy")
    diff = int((a != b).sum())
    # 差异应存在（legacy 对负值有偏置）但不应超过总量的一半
    ok = 0 < diff < a.size // 2
    return ok, f"tie_even vs legacy 差异字节={diff}/{a.size}（absmax={m}）"


def case_weight_modes():
    from event2d_io import synth_events
    x, y, p01, t = synth_events(200_000, seed=11, T_us=5000)
    t0 = int(t.min())
    vq, _ = ref.events_to_voxel_q12(x, y, p01, t, t0, 5000, weight_mode="q12")
    vf, _ = ref.events_to_voxel_q12(x, y, p01, t, t0, 5000, weight_mode="float")
    diff = int((vq != vf).sum())
    rel = diff / vq.size
    # 两种路径应几乎一致（差异仅来自边界进位）
    ok = rel < 1e-3
    return ok, f"q12 vs float 体素差异元素={diff}/{vq.size}（{rel:.2%}）"


def case_design_point_t10():
    """设计点基线：T 默认 10000 µs（合法 5000 / 10000）下的权重分配。"""
    x, y, p01, t = _ev([300], [100], [1], [5000])   # u = 4*5000/10000 = 2.0
    vox, _ = ref.events_to_voxel_q12(x, y, p01, t, 0, 10000)
    ok = (int(vox[2, 40, 60]) == 4096) and (int(np.count_nonzero(vox)) == 1)
    return ok, f"T=10000 基线: bin2={int(vox[2,40,60])}（期望 4096），非零元素={int(np.count_nonzero(vox))}"


def main() -> int:
    cases = [
        ("空窗 → M=0 全零", case_empty),
        ("单事件窗 → 权重分配", case_single),
        ("u 恰为整数 → 单节点", case_u_integer),
        ("u 接近 4 → 末节点不掉出", case_u_last_node),
        ("同址高密度 → int32 饱和", case_saturate),
        ("累加正确性 N×4096", case_accum),
        ("舍入开关 tie_even vs legacy", case_rounding_switch),
        ("权重模式 q12 vs float", case_weight_modes),
        ("T=10000 设计点基线", case_design_point_t10),
    ]
    print("[regression] 边界与口径回归\n")
    npass = 0
    for name, fn in cases:
        try:
            ok, detail = fn()
        except Exception as exc:                    # pragma: no cover
            ok, detail = False, f"EXCEPTION: {exc}"
        npass += int(bool(ok))
        print(f"  [{'PASS' if ok else 'FAIL'}] {name:32s} {detail}")
    print(f"\n  ==> {npass}/{len(cases)} PASS")
    return 0 if npass == len(cases) else 1


if __name__ == "__main__":
    sys.exit(main())
