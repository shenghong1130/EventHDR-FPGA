# -*- coding: utf-8 -*-
"""用交付包真实数据集核对量化阶段（T_SCANQUANT）的数值路径。

交付包位置：DVS_camera/验证资料_20261010/验证资料_20261010/
  dataset/val/event/000N.npy     float32 CHW=(5,600,800)，浮点体素（已是归一化尺度）
  golden/preprocess/000N_event_i8_hwc.bin   int8 (600,800,5) 扁平，交付方 CPU 参考

交付方口径（tools/generate_golden.py）：
  EVENT_SCALE = 1/127 附近；q = clip(trunc((V/absmax(V))/EVENT_SCALE + 0.5), -128, 127)   ← legacy 舍入

本脚本做两件事：
  A) 复现交付方口径（确认我们对其公式的理解正确）
  B) 模拟 FPGA 路径：浮点体素 → 定标成 int32 scratch → 整数域量化（127*V/M）
     看能对到多少字节一致，从而判断"用真实数据打穿量化阶段"是否可行。
"""
import glob
import os
import sys
import numpy as np

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

# 用通配符定位交付包，避免源码里出现非 ASCII 目录名（Windows 下易被编码破坏）
ROOT = r"d:/1.Project/3DGS/DVS_camera"
_hits = glob.glob(os.path.join(ROOT, "*", "*", "dataset", "val", "event", "**", "0000.npy"), recursive=True)
if not _hits:
    print("[错误] 未找到交付包 dataset/val/event/**/0000.npy")
    print("[诊断] DVS_camera 下的子目录：", os.listdir(ROOT))
    raise SystemExit(1)
_f = _hits[0].replace("\\", "/")
V = _f[: _f.rfind("/dataset/")]          # 取到 "dataset" 之前，即交付包根
EVENT_DIR = os.path.join(V, "dataset", "val", "event")
_ev = glob.glob(os.path.join(EVENT_DIR, "**", "0000.npy"), recursive=True)
EVENT_SUB = os.path.dirname(_ev[0]) if _ev else EVENT_DIR
EVENT_SCALE = np.float32(0.007874015718698502)
print(f"[包] {V}")


def main() -> int:
    print(f"{'frame':>6} | {'复现交付方':>10} | {'absmax':>9} | {'int32 路径差异字节':>18}")
    print("-" * 62)
    worst = 0
    for i in range(5):
        npy = np.load(os.path.join(EVENT_SUB, f"{i:04d}.npy"), allow_pickle=False)
        ref = np.fromfile(os.path.join(V, "golden", "preprocess", f"{i:04d}_event_i8_hwc.bin"), dtype=np.int8)

        M = np.abs(npy).max()
        hwc = np.ascontiguousarray((npy / np.float32(M)).transpose(1, 2, 0))   # (600,800,5)

        # A) 复现交付方 legacy 口径
        ref2 = np.clip(np.trunc(hwc / EVENT_SCALE + np.float32(0.5)), -128, 127).astype(np.int8)
        same_a = bool(np.array_equal(ref2.ravel(), ref))

        # B) 模拟 IP 路径：定标为 int32（S 会被 absmax 约掉），整数域 legacy 量化
        S = 1 << 20
        v32 = np.rint(hwc * np.float32(S)).astype(np.int64)
        M32 = np.abs(v32).max()
        q = np.clip(np.trunc(v32 * 127.0 / M32 + 0.5), -128, 127).astype(np.int8)
        diff = int(np.count_nonzero(q.ravel() != ref))
        worst = max(worst, diff)
        pct = 100.0 * diff / ref.size
        print(f"{i:04d}   | {str(same_a):>10} | {M:9.4f} | {diff:8d}  ({pct:.4f}%)")

    print("-" * 62)
    if worst == 0:
        print("[结论] int32 路径可逐字节复现交付方 golden → 可以加 TB 用例")
    else:
        print(f"[结论] int32 路径最大差异 {worst} 字节 → 需先定位差异来源（精度/舍入），再决定 TB 用例口径")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
