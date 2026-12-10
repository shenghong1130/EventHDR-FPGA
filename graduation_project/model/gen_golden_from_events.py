r"""用**外部采集的事件数据**生成预处理 golden（与 gen_golden.py 完全同一口径）。

与 gen_golden.py 的唯一差别：
  gen_golden.py            —— 事件来自 eio.synth_events(n, seed)（合成数据）
  gen_golden_from_events.py —— 事件来自 --events 指定的 bin（你们自己采集的数据）
  其余（ROI/窗口/权重/累加/量化/LDR/输出格式/manifest）逐行复用，保证口径一致。

用法
----
1) 生成 golden（默认 t0 = 事件里最小时间戳，T = 10 ms）
     python model/gen_golden_from_events.py ^
            --events D:\data\events_mine.bin ^
            --out    D:\out\golden_mine ^
            --ldr-bmp D:\data\aps_ldr.bmp

2) 指定窗口起点（推荐：与硬件寄存器 WINDOW_END 对齐）
     python model/gen_golden_from_events.py --events ... --out ... --t0 2786335 --T-us 10000

3) 自检（不碰你们的数据，用合成数据跑一遍，逐字节比对 gen_golden.py 的产物）
     python model/gen_golden_from_events.py --self-check

输入格式（关键，必须 16 字节/条、小端）
--------------------------------------
  offset 0  uint16  x    像素列 0..1279
  offset 2  uint16  y    像素行 0..719
  offset 4  uint8   p    极性，**0 或 1**（不是 0/255）
  offset 5  3 bytes pad  填 0
  offset 8  uint64  t    时间戳，**微秒**
  合计 16 B/条。文件里就是这个结构体一条接一条紧密排列（numpy tofile 默认行为）。

输出（<out>/）
--------------
  voxel_q12_hwc.bin     int32  (600,800,5)  Q12 体素，HWC，row-major，小端
  event_int8_hwc.bin    int8   (600,800,5)  喂 NPU 的最终输出
  ldr_uint8_hwc.bin     uint8  (600,800,3)  LDR 输出（需 --ldr-bmp）
  events_event2d.bin    输入事件的拷贝（带 sha256，便于复现）
  manifest.json         规则/统计/文件 SHA256
  SHA256SUMS            逐文件校验和

判据（与硬件上板一致）
----------------------
  * 三份 bin **逐字节**相同（numpy array_equal / SHA256 比对）
  * manifest.stats.events_kept  == 硬件寄存器 ACCEPTED
  * manifest.stats.absmax       == 硬件寄存器 ABSMAX
  * event_int8 / ldr 允许的差异只有在 "饱和"（saturated=true）时，且需单独记录
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import event2d_io as eio          # noqa: E402
import preprocess_ref as ref      # noqa: E402

ROOT = os.path.dirname(HERE)
ROI = ref.ROI_DEFAULT             # (x0, y0, w, h) = (240, 60, 800, 600)


# ---------------------------------------------------------------- 小工具
def sha256(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for blk in iter(lambda: f.read(1 << 20), b""):
            h.update(blk)
    return h.hexdigest()


def write_bin(path: str, arr: np.ndarray) -> dict:
    a = np.ascontiguousarray(arr)
    a.tofile(path)
    return {
        "dtype": str(a.dtype),
        "shape": list(a.shape),
        "bytes": int(a.nbytes),
        "sha256": sha256(path),
    }


def resize3x3_area(img: np.ndarray) -> np.ndarray:
    r"""3×3 面积平均（APS 4K → DVS 坐标系，等价 cv::resize INTER_AREA）。

    **必须照抄 RTL 的定点公式**（`rtl/rtl/ldr_path.sv:31`，注释称"已全域验证 100% 吻合金标"）：

        out = (Σ9 + 4) * 1821 >> 14

    1821/16384 = 0.111145… ≈ 1/9，但**不是** `sum // 9`，也不是 `round(sum/9)`。
    换成任何"更自然"的写法都会在边界值上差 1，导致 LDR 逐字节比对失败。
    """
    h, w, c = img.shape
    if h % 3 or w % 3:
        raise SystemExit(f"resize3x3 要求宽高都是 3 的倍数，实际 {w}x{h}")
    s = img.astype(np.uint32).reshape(h // 3, 3, w // 3, 3, c).sum(axis=(1, 3))
    out = ((s + 4) * 1821) >> 14
    return np.clip(out, 0, 255).astype(np.uint8)


def kept_count(x, y, t_us, t0: int, T_us: int) -> int:
    """存活事件数：ROI 内且落在半开窗口 [t0, t0+T)（与硬件 ACCEPTED 口径一致）。"""
    x0, y0, w, h = ROI
    m = ((x >= x0) & (x < x0 + w) & (y >= y0) & (y < y0 + h) &
         (t_us >= t0) & (t_us < t0 + T_us))
    return int(m.sum())


# ---------------------------------------------------------------- 主流程
def gen_from_events(events_path: str, out_dir: str, t0: int | None = None,
                    T_us: int = 10000, mode: str = "tie_even",
                    weight_mode: str = "q12", ldr_bmp: str | None = None,
                    layout: str = "golden", aps_bgr: str | None = None,
                    aps_stride: int = 11520, aps_wh=(3840, 2160),
                    resize3x3: bool = False) -> dict:
    """生成 golden。

    layout:
      * ``"golden"``   —— `voxel_q12_hwc.bin` / `event_int8_hwc.bin` / `ldr_uint8_hwc.bin`
                          （与 `model/gen_golden.py` 一致，供内部回归）
      * ``"delivery"`` —— `golden_voxel.int32` / `golden_event.int8` / `ldr/frame0_ldr.rgb`
                          （与 `docs/测试流程_软件侧_20261028.md` 的交付包布局一致）

    aps_bgr: 4K APS 原始帧（3840×2160 BGR，stride 11520 B/行，共 24,883,200 B）。
             给这个参数时用它生成 LDR；ldr_bmp 用于 1280×720 的 BMP，两者取其一。
    """
    os.makedirs(out_dir, exist_ok=True)
    if layout not in ("golden", "delivery"):
        raise SystemExit(f"layout 只能是 golden / delivery，得到 {layout}")

    rec = eio.read_records(events_path)
    n = len(rec)
    if n == 0:
        raise SystemExit(f"事件文件为空：{events_path}")
    x, y, p01, t_us = eio.unpack_records(rec)

    # t0：默认取最小时间戳（与硬件「t0 = t_end - T」对齐时请显式给 --t0）
    if t0 is None:
        t0 = int(t_us.min())
    t0 = int(t0)

    # 事件拷贝（便于复现）
    rec_path = os.path.join(out_dir, "events_event2d.bin")
    nbytes = eio.write_records(rec_path, rec)

    # 体素 + 量化（**与 gen_golden.py 同一函数**）
    vox_chw, sat = ref.events_to_voxel_q12(x, y, p01, t_us, t0, T_us,
                                           weight_mode=weight_mode)
    ev8_chw, m = ref.quantize_int8(vox_chw, mode=mode)
    vox_hwc, ev8_hwc = ref.chw_to_hwc(vox_chw), ref.chw_to_hwc(ev8_chw)

    # 命名按 layout：
    #   golden   → 内部回归命名（与 gen_golden.py 一致）
    #   delivery → 交付包命名（与 docs/测试流程_软件侧_20261028.md 一致）
    if layout == "delivery":
        vox_name, ev_name, ldr_name = "golden_voxel.int32", "golden_event.int8", "ldr/frame0_ldr.rgb"
        os.makedirs(os.path.join(out_dir, "ldr"), exist_ok=True)
    else:
        vox_name, ev_name, ldr_name = "voxel_q12_hwc.bin", "event_int8_hwc.bin", "ldr_uint8_hwc.bin"

    files = {
        vox_name: write_bin(os.path.join(out_dir, vox_name), vox_hwc),
        ev_name: write_bin(os.path.join(out_dir, ev_name), ev8_hwc),
    }

    # ---- LDR：优先 4K BGR 原始帧，其次 1280x720 BMP ----
    ldr_arr = None
    if aps_bgr and os.path.isfile(aps_bgr):
        raw = np.fromfile(aps_bgr, dtype=np.uint8)
        w, h = aps_wh
        need = aps_stride * h
        if raw.size < need:
            print(f"[gen] APS BGR 太小：{raw.size} < {need}，跳过 LDR")
        else:
            # stride 可能带填充；裁掉每行尾部填充后再 reshape
            img = raw[:need].reshape(h, aps_stride)[:, : w * 3].reshape(h, w, 3)
            if resize3x3:
                img = resize3x3_area(img)
                print(f"[gen] resize3x3 -> {img.shape}")
            ldr_arr = ref.ldr_prepare(img, bgr_in=True)
    elif aps_bgr:
        print(f"[gen] APS BGR 不存在，跳过: {aps_bgr}")

    if ldr_arr is None and ldr_bmp and os.path.isfile(ldr_bmp):
        try:
            import cv2
            bmp = cv2.imread(ldr_bmp, cv2.IMREAD_COLOR)      # BGR
            ldr_arr = ref.ldr_prepare(bmp, bgr_in=True)
        except Exception as exc:                              # pragma: no cover
            print(f"[gen] LDR 生成跳过: {exc}")
    elif ldr_arr is None and ldr_bmp:
        print(f"[gen] LDR 文件不存在，跳过: {ldr_bmp}")

    if ldr_arr is not None:
        files[ldr_name] = write_bin(os.path.join(out_dir, ldr_name), ldr_arr)

    kept = kept_count(x, y, t_us, t0, T_us)
    manifest = {
        "sample": f"external({os.path.basename(events_path)})",
        "geometry": {"sensor": [1280, 720], "roi": list(ROI), "out_hw": [600, 800]},
        "rules": {
            "weight": ("u_q12 = round_half_even((t-t0)*4*4096/T); w_R = u_q12 & 0xFFF; w_L = 4096 - w_R"
                       if weight_mode == "q12"
                       else "w_R = rint(frac*4096); w_L = 4096 - w_R (demo 路径)"),
            "accum": "event order, int32, saturate",
            "quant": ("round_half_even(127*V/M)" if mode == "tie_even"
                      else "trunc(127*V/M + 0.5)") + ", clip[-128,127]",
            "ldr": "no gamma, center ROI crop, BGR->RGB, uint8",
            "window": f"[t0, t0+{T_us}us), 5 bins",
        },
        "stats": {
            "events_total": int(n),
            "events_kept": kept,
            "absmax": int(m),
            "saturated": bool(sat),
            "t0_us": t0,
            "T_us": int(T_us),
            "t_min_us": int(t_us.min()),
            "t_max_us": int(t_us.max()),
        },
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


# ---------------------------------------------------------------- 自检
def self_check() -> bool:
    """用合成数据跑一遍本脚本，与 gen_golden.py 的产物逐字节比对。

    这一步证明「本脚本的算法路径与既有 golden 完全一致」，
    之后换成你们的数据只需相信数据、不用怀疑算法。
    """
    import tempfile
    import gen_golden as gg

    ok = True
    with tempfile.TemporaryDirectory() as td:
        d1 = os.path.join(td, "a")
        d2 = os.path.join(td, "b")
        os.makedirs(d1, exist_ok=True)

        # 用 gen_golden 的合成事件落一份 bin，再喂给本脚本
        x, y, p01, t_us = eio.synth_events(200000, seed=0, T_us=10000.0)
        rec = eio.pack_records(x, y, p01, t_us)
        ev_bin = os.path.join(d1, "synth.bin")
        eio.write_records(ev_bin, rec)

        m_ref = gg.gen(d1, n=200000, seed=0, T_us=10000)
        m_new = gen_from_events(ev_bin, d2, t0=int(t_us.min()), T_us=10000)

        for nm in ("voxel_q12_hwc.bin", "event_int8_hwc.bin"):
            dt = np.int32 if "voxel" in nm else np.int8
            a = np.fromfile(os.path.join(d1, nm), dtype=dt)
            b = np.fromfile(os.path.join(d2, nm), dtype=dt)
            same = (a.shape == b.shape) and bool(np.array_equal(a, b))
            print(f"[self] {nm:24s} {'OK' if same else 'MISMATCH'}  n={a.size}")
            ok = ok and same

        for k in ("events_kept", "absmax"):
            same = m_ref["stats"][k] == m_new["stats"][k]
            print(f"[self] stats.{k:12s} ref={m_ref['stats'][k]} new={m_new['stats'][k]} "
                  f"{'OK' if same else 'MISMATCH'}")
            ok = ok and same

    print(f"[self] {'SELF_CHECK_PASS' if ok else 'SELF_CHECK_FAIL'}")
    return ok


# ---------------------------------------------------------------- CLI
def main() -> int:
    ap = argparse.ArgumentParser(
        description="用外部事件数据生成预处理 golden（与 gen_golden.py 同口径）")
    ap.add_argument("--events", help="输入事件 bin（16 B/条，见文件头注释）")
    ap.add_argument("--out", default=os.path.join(ROOT, "out_golden_ext"))
    ap.add_argument("--t0", type=int, default=None,
                    help="窗口起点（µs）。默认取事件最小时间戳")
    ap.add_argument("--T-us", type=int, default=10000, help="窗宽（µs），设计点 10000")
    ap.add_argument("--mode", choices=["tie_even", "legacy"], default="tie_even")
    ap.add_argument("--weight-mode", choices=["q12", "float"], default="q12")
    ap.add_argument("--ldr-bmp", default=None, help="APS 帧 BMP（1280x720，BGR 读入）")
    ap.add_argument("--aps-bgr", default=None,
                    help="APS 4K 原始帧（3840x2160 BGR，stride 11520，共 24,883,200 B）")
    ap.add_argument("--aps-stride", type=int, default=11520,
                    help="4K BGR 的每行字节数，默认 11520（无填充）")
    ap.add_argument("--layout", choices=["golden", "delivery"], default="golden",
                    help="输出命名：golden=内部回归名；delivery=交付包名"
                         "（golden_voxel.int32 / golden_event.int8 / ldr/frame0_ldr.rgb）")
    ap.add_argument("--resize3x3", action="store_true",
                    help="APS 先做 3x3 面积平均（4K->1280x720），对应硬件 FLAGS[2]=RESIZE3X3。"
                         "交付包 case_1/case_2 的 FLAGS=0x26 含此位，必须开")
    ap.add_argument("--self-check", action="store_true",
                    help="用合成数据自检（与 gen_golden.py 逐字节比对）")
    args = ap.parse_args()

    if args.self_check:
        return 0 if self_check() else 1

    if not args.events:
        ap.error("必须给 --events，或用 --self-check 自检")

    m = gen_from_events(args.events, args.out, t0=args.t0, T_us=args.T_us,
                        mode=args.mode, weight_mode=args.weight_mode,
                        ldr_bmp=args.ldr_bmp, layout=args.layout,
                        aps_bgr=args.aps_bgr, aps_stride=args.aps_stride,
                        resize3x3=args.resize3x3)
    print(f"[gen] 输出目录: {args.out}")
    for k, v in m["files"].items():
        print(f"[gen]   {k:24s} {v['dtype']:8s} {v['shape']} {v['bytes']} B  "
              f"sha256={v['sha256'][:16]}")
    print(f"[gen] t0={m['stats']['t0_us']} T={m['stats']['T_us']}us "
          f"kept={m['stats']['events_kept']}/{m['stats']['events_total']} "
          f"absmax={m['stats']['absmax']} saturated={m['stats']['saturated']}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
