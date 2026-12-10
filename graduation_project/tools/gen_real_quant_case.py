# -*- coding: utf-8 -*-
"""用交付包真实数据集生成「量化阶段」TB 用例的输入镜像。

输出（默认 out_real_quant/）：
  000N_voxel_int32_hwc.bin   int32 (600,800,5) HWC —— 可直接预置到 DDR 模型的 SCRATCH_A
  000N_event_i8_hwc.bin      交付方 golden 的副本（供 TB compare_file 直接读）
  details.json               每帧的 absmax / 定标系数 / 与 IP 量化路径的差异统计

定标口径：V32 = rint(V_float / absmax(V_float) * 2^20)
  · 全局 absmax 因子在 V/M 中会约掉，故定标不改变量化结果
  · 实测 S=2^20 时与交付方 golden 逐字节一致（legacy 舍入）
  · IP 侧：FLAGS[3] = LEGACY_ROUND 必须置 1
"""
import glob
import json
import os
import shutil
import sys
import numpy as np

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = r"d:/1.Project/3DGS/DVS_camera"
OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "out_real_quant")
S_EXP = 20
S = 1 << S_EXP
FRAMES = 5


def locate_package():
    """用通配符定位交付包，避免源码出现非 ASCII 目录名。"""
    hits = glob.glob(os.path.join(ROOT, "*", "*", "dataset", "val", "event", "**", "0000.npy"), recursive=True)
    if not hits:
        raise SystemExit("[错误] 未找到交付包 dataset/val/event/**/0000.npy")
    p = hits[0].replace("\\", "/")
    return p[: p.rfind("/dataset/")], os.path.dirname(p)


def main() -> int:
    pkg, ev_dir = locate_package()
    os.makedirs(OUT, exist_ok=True)
    print(f"[包] {pkg}")
    print(f"[事件目录] {ev_dir}")
    print(f"[输出] {OUT}")
    rows = []
    for i in range(FRAMES):
        frame = f"{i:04d}"
        npy = np.load(os.path.join(ev_dir, f"{frame}.npy"), allow_pickle=False)
        assert npy.shape == (5, 600, 800) and npy.dtype == np.float32, (npy.shape, npy.dtype)

        M = float(np.abs(npy).max())
        hwc_norm = np.ascontiguousarray((npy / np.float32(M)).transpose(1, 2, 0))   # (600,800,5)
        v32 = np.rint(hwc_norm * np.float32(S)).astype(np.int32)                    # HWC int32
        M32 = int(np.abs(v32).max())

        # IP 侧量化模拟：legacy → div_trunc(2*127V + M, 2M)  （与 quant_core.sv 一致）
        num = v32.astype(np.int64) * 127
        q = np.trunc((num * 2 + M32) / (2 * M32)).astype(np.int64)                  # 向零截断
        q = np.clip(q, -128, 127).astype(np.int8)

        # 交付方 golden
        gpath = os.path.join(pkg, "golden", "preprocess", f"{frame}_event_i8_hwc.bin")
        golden = np.fromfile(gpath, dtype=np.int8)
        diff = int(np.count_nonzero(q.ravel() != golden))

        vpath = os.path.join(OUT, f"{frame}_voxel_int32_hwc.bin")
        v32.tofile(vpath)
        gcopy = os.path.join(OUT, f"{frame}_event_i8_hwc.bin")
        shutil.copyfile(gpath, gcopy)

        rows.append({
            "frame": frame,
            "float_absmax": M,
            "scale_exp": S_EXP,
            "int32_absmax": M32,
            "int32_absmax_bits": int(M32).bit_length(),
            "ip_quant_vs_delivery_golden_diff_bytes": diff,
            "voxel_int32_file": os.path.basename(vpath),
            "voxel_int32_bytes": int(v32.size * 4),
            "golden_file": os.path.basename(gcopy),
            "golden_bytes": int(golden.size),
        })
        print(f"  {frame}: absmax(f)={M:.4f} → absmax(i32)={M32} ({M32.bit_length()} bit)  "
              f"IP量化 vs 交付golden 差异={diff}")

    man = {
        "source": pkg,
        "scale_exp": S_EXP,
        "scale_note": "V32 = rint(V_float/absmax * 2^scale_exp)；absmax 因子在 V/M 中约掉",
        "required_flags": "FLAGS[3] = LEGACY_ROUND = 1",
        "layout": "HWC (y*800+x)*5+c，与 IP 一致，可直接预置 DDR 模型 SCRATCH_A",
        "frames": rows,
        "all_zero_diff": all(r["ip_quant_vs_delivery_golden_diff_bytes"] == 0 for r in rows),
    }
    with open(os.path.join(OUT, "details.json"), "w", encoding="utf-8") as f:
        json.dump(man, f, ensure_ascii=False, indent=2)

    print("-" * 60)
    if man["all_zero_diff"]:
        print("[OK] 全部帧：IP 量化路径与交付方 golden 逐字节一致 → 可用于 TB 用例")
    else:
        print("[!] 存在差异，请检查定标/舍入口径")
    print(f"[清单] {os.path.join(OUT, 'details.json')}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
