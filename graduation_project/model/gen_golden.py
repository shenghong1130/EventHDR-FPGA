"""生成预处理 golden 产物，并与既有 golden_demo 逐字节比对自检。

产物（<out>/）：
  voxel_q12_hwc.bin     Q12 int32 体素（DDR 工作区镜像，HWC row-major LE）
  event_int8_hwc.bin    event 分支最终输出（喂 NPU）
  ldr_uint8_hwc.bin     LDR 分支输出（无 gamma）
  manifest.json         规则/统计/文件 SHA256
  SHA256SUMS

自检（--check-demo）：复刻 rehdr06_cpu_run/tools/demo_golden_layout.py 的合成事件与
浮点权重路径，与该项目已发布的 golden（voxel_q12.bin / event_int8.bin）逐字节比对。

用法：
  python model/gen_golden.py --out out_golden --check-demo
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import event2d_io as eio          # noqa: E402
import preprocess_ref as ref      # noqa: E402

DEMO_DIR = r"d:/1.Project/3DGS/DVS_camera/rehdr06_cpu_run/golden_demo"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def sha256(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for blk in iter(lambda: f.read(1 << 20), b""):
            h.update(blk)
    return h.hexdigest()


def write_bin(path: str, arr: np.ndarray) -> dict:
    a = np.ascontiguousarray(arr)
    a.tofile(path)
    return {"dtype": str(a.dtype), "shape": list(a.shape),
            "bytes": int(os.path.getsize(path)), "sha256": sha256(path)}


# --------------------------------------------------------------------------- demo 比对
def check_demo(verbose: bool = True) -> bool:
    """与 golden_demo 逐字节比对（复刻其合成数据与浮点权重路径）。"""
    demo_vox = os.path.join(DEMO_DIR, "voxel_q12.bin")
    demo_evt = os.path.join(DEMO_DIR, "event_int8.bin")
    if not (os.path.isfile(demo_vox) and os.path.isfile(demo_evt)):
        print(f"[check-demo] SKIP: 未找到 {DEMO_DIR} 下的 golden 产物")
        return False

    # ---- 复刻 demo_golden_layout.py 的事件合成（rng 调用顺序必须一致）
    n, T_us = 200000, 5000.0
    rng = np.random.default_rng(0)
    x = rng.integers(0, 1280, n)
    y = rng.integers(0, 720, n)
    t = np.sort(rng.uniform(0.0, T_us, n))            # 浮点 µs（demo 原样）
    p = rng.integers(0, 2, n) * 2 - 1                 # ±1

    x0, y0, _, _ = ref.ROI_DEFAULT
    keep = (x >= x0) & (x < x0 + 800) & (y >= y0) & (y < y0 + 600)
    t0 = float(t[keep].min())                         # demo: t0 = tc.min()

    vox_chw, sat = ref.events_to_voxel_q12(
        x, y, p, t, t0, T_us, weight_mode="float")
    vox_hwc = ref.chw_to_hwc(vox_chw)
    ev8_chw, m = ref.quantize_int8(vox_chw, mode="tie_even")
    ev8_hwc = ref.chw_to_hwc(ev8_chw)

    ref_vox = np.fromfile(demo_vox, dtype=np.int32).reshape(600, 800, 5)
    ref_evt = np.fromfile(demo_evt, dtype=np.int8).reshape(600, 800, 5)

    dv = int((vox_hwc != ref_vox).sum())
    de = int((ev8_hwc != ref_evt).sum())
    ok = (dv == 0 and de == 0)
    if verbose:
        print(f"[check-demo] 参照 golden_demo（合成 {n} 事件, T={T_us:.0f}us, t0={t0:.1f}）")
        print(f"[check-demo] voxel  差异元素 = {dv} / {vox_hwc.size}   absmax={m}")
        print(f"[check-demo] event8 差异字节 = {de} / {ev8_hwc.size}   saturated={sat}")
        print(f"[check-demo] 结论: {'逐字节一致 PASS' if ok else '不一致 FAIL'}")
    return ok


# --------------------------------------------------------------------------- golden 生成
def gen(out_dir: str, n: int = 200000, seed: int = 0, T_us: int = 10000,
        mode: str = "tie_even", weight_mode: str = "q12",
        ldr_bmp: str | None = None) -> dict:
    os.makedirs(out_dir, exist_ok=True)

    x, y, p01, t_us = eio.synth_events(n, seed=seed, T_us=float(T_us))
    rec = eio.pack_records(x, y, p01, t_us)
    rec_path = os.path.join(out_dir, "events_event2d.bin")
    nbytes = eio.write_records(rec_path, rec)

    t0 = int(t_us.min())
    vox_chw, sat = ref.events_to_voxel_q12(x, y, p01, t_us, t0, T_us, weight_mode=weight_mode)
    ev8_chw, m = ref.quantize_int8(vox_chw, mode=mode)
    vox_hwc, ev8_hwc = ref.chw_to_hwc(vox_chw), ref.chw_to_hwc(ev8_chw)

    files = {
        "voxel_q12_hwc.bin": write_bin(os.path.join(out_dir, "voxel_q12_hwc.bin"), vox_hwc),
        "event_int8_hwc.bin": write_bin(os.path.join(out_dir, "event_int8_hwc.bin"), ev8_hwc),
    }

    if ldr_bmp and os.path.isfile(ldr_bmp):
        try:
            import cv2
            bmp = cv2.imread(ldr_bmp, cv2.IMREAD_COLOR)          # BGR
            ldr = ref.ldr_prepare(bmp, bgr_in=True)
            files["ldr_uint8_hwc.bin"] = write_bin(os.path.join(out_dir, "ldr_uint8_hwc.bin"), ldr)
        except Exception as exc:                                  # pragma: no cover
            print(f"[gen] LDR 生成跳过: {exc}")

    # 存活事件数：ROI 内且落在半开窗口 [t0, t0+T) 内（与硬件 ACCEPTED 口径一致）
    kept = int((((x >= 240) & (x < 1040) & (y >= 60) & (y < 660)) &
                (t_us >= t0) & (t_us < t0 + T_us)).sum())
    manifest = {
        "sample": f"synth(seed={seed}, n={n})",
        "geometry": {"sensor": [1280, 720], "roi": [240, 60, 800, 600], "out_hw": [600, 800]},
        "rules": {
            "weight": ("u_q12 = round_half_even((t-t0)*4*4096/T); w_R = u_q12 & 0xFFF; w_L = 4096 - w_R"
                       if weight_mode == "q12" else "w_R = rint(frac*4096); w_L = 4096 - w_R (demo 路径)"),
            "accum": "event order, int32, saturate",
            "quant": ("round_half_even(127*V/M)" if mode == "tie_even" else "trunc(127*V/M + 0.5)") + ", clip[-128,127]",
            "ldr": "no gamma, center ROI crop, BGR->RGB, uint8",
            "window": f"[t0, t0+{T_us}us), 5 bins",
        },
        "stats": {"events_total": int(n), "events_kept": kept, "absmax": int(m), "saturated": bool(sat),
                  "t0_us": t0, "T_us": int(T_us)},
        "files": files,
        "events_file": {"path": "events_event2d.bin", "bytes": nbytes,
                        "sha256": sha256(rec_path)},
    }
    with open(os.path.join(out_dir, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2, ensure_ascii=False)
    with open(os.path.join(out_dir, "SHA256SUMS"), "w", encoding="utf-8") as f:
        for nm in sorted(files):
            f.write(f"{files[nm]['sha256']}  {nm}\n")
    return manifest


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default=os.path.join(ROOT, "out_golden"))
    ap.add_argument("--n", type=int, default=200000)
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--T-us", type=int, default=10000)   # 设计点固定 T=10ms；check_demo 内部仍用 5000（冻结锚点）
    ap.add_argument("--mode", choices=["tie_even", "legacy"], default="tie_even")
    ap.add_argument("--weight-mode", choices=["q12", "float"], default="q12")
    ap.add_argument("--ldr-bmp", default=None)
    ap.add_argument("--check-demo", action="store_true")
    args = ap.parse_args()

    m = gen(args.out, n=args.n, seed=args.seed, T_us=args.T_us,
            mode=args.mode, weight_mode=args.weight_mode, ldr_bmp=args.ldr_bmp)
    print(f"[gen] 输出目录: {args.out}")
    for k, v in m["files"].items():
        print(f"[gen]   {k:24s} {v['dtype']:8s} {v['shape']} {v['bytes']} B  sha256={v['sha256'][:16]}")
    print(f"[gen] absmax={m['stats']['absmax']}  kept={m['stats']['events_kept']}/{m['stats']['events_total']}"
          f"  saturated={m['stats']['saturated']}")

    rc = 0
    if args.check_demo:
        rc = 0 if check_demo() else 1
    return rc


if __name__ == "__main__":
    sys.exit(main())
