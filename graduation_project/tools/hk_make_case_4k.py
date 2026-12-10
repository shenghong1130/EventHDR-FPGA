# -*- coding: utf-8 -*-
"""方案 A：把 1280x720 帧 3x 最近邻放大铺满 3840x2160 画布
   ⇒ IP 的 F_RESIZE3X3 读出 ROI(240,60,2400,1800) 再 3x 缩小 = 原图 (80+i, 20+j)
   LDR 金标 = 原图 [20:620, 80:880]（RGB）
"""
import argparse, csv, os
import numpy as np
import matplotlib.image as mpimg

H, W = 600, 800
HOT = [(974, 283), (411, 323)]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--csv', required=True); ap.add_argument('--png', required=True)
    ap.add_argument('--out', required=True)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)

    ts, xs, ys, ps = [], [], [], []
    with open(a.csv, newline='') as f:
        for r in csv.DictReader(f):
            ts.append(int(r['timestamp_us'])); xs.append(int(r['x']))
            ys.append(int(r['y']));            ps.append(int(r['polarity']))
    t = np.array(ts, np.uint64); x = np.array(xs, np.uint16)
    y = np.array(ys, np.uint16); p = np.array(ps, np.uint8)
    keep = np.ones(len(t), bool)
    for (hx, hy) in HOT:
        keep &= ~((x == hx) & (y == hy))
    x, y, p, t = x[keep], y[keep], p[keep], t[keep]

    rec = np.zeros((len(t), 16), np.uint8)
    rec[:, 0] = x & 0xFF; rec[:, 1] = (x >> 8) & 0xFF
    rec[:, 2] = y & 0xFF; rec[:, 3] = (y >> 8) & 0xFF
    rec[:, 4] = p
    rec[:, 8:] = t.view(np.uint8).reshape(-1, 8)
    rec.tofile(os.path.join(a.out, 'events_event2d.bin'))
    print(f'events: {len(t):,} 条  tmin={int(t.min())}')

    img = mpimg.imread(a.png)[:, :, :3]
    if img.dtype != np.uint8:
        img = (img * 255.0 + 0.5).astype(np.uint8)
    big = np.repeat(np.repeat(img, 3, axis=0), 3, axis=1)      # 2160x3840 RGB
    canvas = big[:, :, ::-1]                                    # 输入 BGR
    canvas.tofile(os.path.join(a.out, 'aps_frame_frame.bin'))
    print(f'aps: {canvas.shape} (3x 放大后 BGR)')

    golden = img[60:60 + H, 240:240 + W, :]                       # RGB
    np.ascontiguousarray(golden).tofile(os.path.join(a.out, 'ldr_golden_frame.bin'))
    print(f'ldr golden: {golden.shape} = 原图[60:660, 240:1040]')
    open(os.path.join(a.out, 'meta.txt'), 'w', encoding='utf-8').write(
        f'tmin={int(t.min())}\nT=10000\nrecords={len(t)}\nupscale3=1\n'
        f'ldr_roi_in_source=240,60,800,600\nhot_excluded={HOT}\n')


if __name__ == '__main__':
    main()
