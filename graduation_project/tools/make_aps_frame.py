"""把交付包 LDR BMP 构造成 1280x720 APS 帧（供 RTL LDR 通路仿真），并复制对应 golden。

用法：
  python tools/make_aps_frame.py \
      --bmp  ../../../验证资料_20261010/验证资料_20261010/dataset/val/LDR/9c/0000.bmp \
      --golden ../../../验证资料_20261010/验证资料_20261010/golden/preprocess/0000_ldr_u8_hwc.bin \
      --out  out_golden --name 0000

产物（<out>/）：
  aps_frame_<name>.bin    1280x720x3 BGR（中心 ROI 处放 BMP 内容，其余填 0）
  ldr_golden_<name>.bin   交付包 LDR golden（uint8 HWC 600x800x3）
"""
from __future__ import annotations

import argparse
import os
import shutil
import struct

import numpy as np

SENSOR_WH = (1280, 720)
ROI = (240, 60, 800, 600)          # x0, y0, w, h


def read_bmp_bgr(path: str) -> np.ndarray:
    """极简 24bit BMP 读取（不依赖 OpenCV）：返回 (h, w, 3) BGR、top-down。"""
    with open(path, "rb") as f:
        data = f.read()
    if data[:2] != b"BM":
        raise ValueError("not a BMP file")
    pix_off = struct.unpack_from("<I", data, 10)[0]
    w = struct.unpack_from("<i", data, 18)[0]
    h = struct.unpack_from("<i", data, 22)[0]
    bpp = struct.unpack_from("<H", data, 28)[0]
    if bpp != 24:
        raise ValueError(f"expect 24bpp, got {bpp}")
    row_bytes = ((w * 3 + 3) // 4) * 4
    arr = np.frombuffer(data, dtype=np.uint8, count=row_bytes * abs(h), offset=pix_off)
    arr = arr.reshape(abs(h), row_bytes)[:, : w * 3].reshape(abs(h), w, 3)
    if h > 0:                       # 正 height = bottom-up
        arr = arr[::-1]
    return arr


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--bmp", required=True)
    ap.add_argument("--golden", required=True)
    ap.add_argument("--out", default="out_golden")
    ap.add_argument("--name", default="0000")
    args = ap.parse_args()

    os.makedirs(args.out, exist_ok=True)
    x0, y0, rw, rh = ROI

    bmp = read_bmp_bgr(args.bmp)
    if bmp.shape != (rh, rw, 3):
        raise ValueError(f"BMP shape {bmp.shape} != expected {(rh, rw, 3)}")

    frame = np.zeros((SENSOR_WH[1], SENSOR_WH[0], 3), dtype=np.uint8)
    frame[y0:y0 + rh, x0:x0 + rw, :] = bmp

    fpath = os.path.join(args.out, f"aps_frame_{args.name}.bin")
    frame.tofile(fpath)
    gpath = os.path.join(args.out, f"ldr_golden_{args.name}.bin")
    shutil.copyfile(args.golden, gpath)

    print(f"[aps] frame  {fpath}  {frame.nbytes} B  shape={frame.shape}")
    print(f"[aps] golden {gpath}  {os.path.getsize(gpath)} B")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
