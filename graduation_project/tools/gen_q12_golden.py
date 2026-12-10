# -*- coding: utf-8 -*-
"""生成 IP 口径的 Q12 金标（voxel int32 + event int8）
   voxel: 4096 = 1 个事件；u=(t-t0)*4*4096/T，bin=u>>12，w_R=u&0xFFF，w_L=4096-w_R，带极性，int32 饱和
   int8 : q = round_half_even(127*V/M)，clip[-128,127]
用法：
   python tools/gen_q12_golden.py --events <bin> --t0 <us> --out <dir> --roi 240,60 [--round floor|even|up]
"""
import argparse, os
import numpy as np

H, W, BINS = 600, 800, 5
SZ_EV = 2_400_000


def load_events(path):
    raw = open(path, 'rb').read()
    n = len(raw) // 16
    a = np.frombuffer(raw, dtype=np.uint8).reshape(n, 16)
    x = a[:, 0].astype(np.int64) | (a[:, 1].astype(np.int64) << 8)
    y = a[:, 2].astype(np.int64) | (a[:, 3].astype(np.int64) << 8)
    p = a[:, 4].astype(np.int64)
    t = a[:, 8:].copy().view(np.uint64).ravel().astype(np.int64)
    return x, y, p, t


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--events', required=True)
    ap.add_argument('--t0', type=int, required=True)
    ap.add_argument('--T', type=int, default=10000)
    ap.add_argument('--roi', default='240,60')
    ap.add_argument('--round', default='floor', choices=['floor', 'even', 'up'])
    ap.add_argument('--out', required=True)
    ap.add_argument('--name', default='')
    a = ap.parse_args()

    rx, ry = [int(v) for v in a.roi.split(',')]
    x, y, p, t = load_events(a.events)
    inw = (t >= a.t0) & (t < a.t0 + a.T)
    xg = x - rx; yg = y - ry
    inr = (xg >= 0) & (xg < W) & (yg >= 0) & (yg < H)
    m = inw & inr
    xg, yg, p, t = xg[m], yg[m], p[m], t[m]
    n = len(t)

    num = (t - a.t0).astype(np.int64) * 4 * 4096
    if a.round == 'floor':
        u = num // a.T
    elif a.round == 'up':
        u = (num + a.T // 2) // a.T          # round-half-up
    else:                                     # round-half-even
        q, r = np.divmod(num, a.T)
        half = a.T // 2
        u = q + ((r > half) | ((r == half) & (q & 1)))
    u = np.clip(u, 0, 4 * 4096)
    bl = (u >> 12).astype(np.int64)
    wr = (u & 0xFFF).astype(np.int64)
    wl = 4096 - wr
    sgn = np.where(p != 0, 1, -1).astype(np.int64)      # 极性：p=1 → +，p=0 → −

    vox = np.zeros(H * W * BINS, np.int64)
    for b, w in ((bl, wl), (bl + 1, wr)):
        ok = (b >= 0) & (b < BINS) & (w != 0)
        e = (yg[ok] * W + xg[ok]) * BINS + b[ok]
        np.add.at(vox, e, (sgn * w)[ok])
    vox = np.clip(vox, -2**31, 2**31 - 1).astype(np.int32).reshape(H, W, BINS)

    M = int(np.abs(vox.astype(np.int64)).max()) or 1
    v = vox.astype(np.int64)
    # round_half_even(127*V/M)
    nume = 127 * v
    q, r = np.divmod(np.abs(nume), M)
    q = np.where((2 * r > M) | ((2 * r == M) & (q & 1)), q + 1, q)
    q = np.where(nume < 0, -q, q)
    i8 = np.clip(q, -128, 127).astype(np.int8)

    os.makedirs(a.out, exist_ok=True)
    vo = os.path.join(a.out, 'voxel_q12_hwc.bin')
    eo = os.path.join(a.out, 'event_int8_hwc.bin')
    vox.tofile(vo); i8.tofile(eo)
    print(f'[{a.name or os.path.basename(a.out)}] ev={n:,} in ROI  M={M:,} ({M/4096:.3f} ev)  '
          f'nonzero vox={int((vox!=0).sum()):,}  int8 nonzero={int((i8!=0).sum())}')
    print(f'  -> {vo} ({os.path.getsize(vo):,} B)  {eo} ({os.path.getsize(eo):,} B)')


if __name__ == '__main__':
    main()
