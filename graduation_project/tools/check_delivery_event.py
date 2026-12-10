"""交付包 event golden 交叉核查（纯 Python，不依赖 RTL）。

目的：交付包提供了 float32 体素 npy + int8 golden，可在**口径层**交叉验证：
  ① 交付方口径（float 归一化 + round-half-even + clip）能否复现其 golden；
  ② 若改为 **Q12 定点口径**（scratch = round(V×4096) 后再量化，与 RTL 一致），
     与交付 golden 的差异有多大 —— 即"Q12 引入的差异"的定量上界。

用法：
  python tools/check_delivery_event.py --dir <交付包根> --name 0000
"""
from __future__ import annotations

import argparse
import os

import numpy as np

H, W, C = 600, 800, 5


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", required=True, help="验证资料_20261010 根目录")
    ap.add_argument("--name", default="0000")
    args = ap.parse_args()

    npy_p = os.path.join(args.dir, "dataset", "val", "event", "9c", f"{args.name}.npy")
    gold_p = os.path.join(args.dir, "golden", "preprocess", f"{args.name}_event_i8_hwc.bin")

    v = np.load(npy_p)
    print(f"[in] {npy_p}")
    print(f"     shape={v.shape} dtype={v.dtype} min={v.min():.6g} max={v.max():.6g}")

    # 统一成 HWC (600, 800, 5)
    if v.shape == (C, H, W):
        vhwc = np.transpose(v, (1, 2, 0))
    elif v.shape == (H, W, C):
        vhwc = v
    elif v.shape == (C, H, W)[::-1]:
        vhwc = np.transpose(v, (2, 1, 0))[::-1, ::-1, :]
    else:
        raise SystemExit(f"unexpected npy shape {v.shape}")

    gold = np.fromfile(gold_p, dtype=np.uint8)
    if gold.size != H * W * C:
        raise SystemExit(f"golden size {gold.size} != {H*W*C}")
    g = gold.view(np.int8).reshape(H, W, C)

    # ---- 口径 ①：交付方（float 域归一化 + round-half-even + clip）
    M_f = np.abs(vhwc).max()
    q_f = np.clip(np.rint(vhwc / M_f * 127.0), -127, 127).astype(np.int8)

    # ---- 口径 ②：Q12 定点（scratch = round(V×4096)，再按 RTL 口径量化）
    vq = np.rint(vhwc * 4096.0).astype(np.int64)
    M_q = np.abs(vq).max()
    q_q = np.clip(np.rint(vq.astype(np.float64) / float(M_q) * 127.0), -127, 127).astype(np.int8)

    # ---- 口径 ③：交付方 C++ 实际口径（float32 归一化 + trunc(x+0.5)，注意 (int) 向零截断）
    xn = (vhwc.astype(np.float32) / np.float32(M_f)).astype(np.float32)
    x3 = (xn.astype(np.float64) / np.float64(np.float32(1.0 / 127.0))) + 0.5
    q_c = np.clip(np.trunc(x3), -128, 127).astype(np.int8)

    print(f"[ref] float absmax = {M_f:.6g}    Q12 absmax = {M_q}  (= {M_q/4096:.6g} 计数)")
    for tag, q in (("float口径", q_f), ("Q12口径", q_q), ("交付C++口径", q_c)):
        d = (q != g)
        n = int(d.sum())
        print(f"[cmp] {tag:8s}: 差异 {n} / {g.size}  ({n / g.size * 100:.4f}%)")
        if n:
            idx = np.argwhere(d)[:6]
            for i, j, k in idx:
                print(f"        @({i},{j},{k})  {tag}={int(q[i,j,k]):4d}  golden={int(g[i,j,k]):4d}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
