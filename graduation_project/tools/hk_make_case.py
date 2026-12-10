# -*- coding: utf-8 -*-
"""把华科/北航数据的一帧做成我们板子的用例目录（out_hk/<name>/）
   - events_event2d.bin : 原始 1280x720 坐标、剔除 2 个热点、16B/条
   - aps_frame_frame.bin: 3840x2160 BGR 画布（stride 11520），1280x720 帧贴在左上
   - ldr_golden_frame.bin: ROI(240,60,800,600) 裁剪，RGB（= 原图直取）
"""
import argparse, csv, os, sys
import numpy as np
import matplotlib.image as mpimg

H, W = 600, 800
RX, RY = 240, 60
HOT = [(974, 283), (411, 323)]          # 原始 1280x720 坐标下的两个热点


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--csv', required=True)
    ap.add_argument('--png', required=True)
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
    print(f'CSV {len(ts):,} ⇒ 剔除热点后 {len(t):,}（tmin={int(t.min())}）')

    rec = np.zeros((len(t), 16), np.uint8)
    rec[:, 0] = x & 0xFF; rec[:, 1] = (x >> 8) & 0xFF
    rec[:, 2] = y & 0xFF; rec[:, 3] = (y >> 8) & 0xFF
    rec[:, 4] = p
    rec[:, 8:] = t.view(np.uint8).reshape(-1, 8)
    ev = os.path.join(a.out, 'events_event2d.bin')
    rec.tofile(ev)
    print(f'  events_event2d.bin {os.path.getsize(ev):,} B  记录 {len(t):,}')

    img = mpimg.imread(a.png)[:, :, :3]
    if img.dtype != np.uint8:
        img = (img * 255.0 + 0.5).astype(np.uint8)
    print(f'  PNG {img.shape} dtype={img.dtype}')
    canvas = np.zeros((2160, 3840, 3), np.uint8)
    canvas[0:img.shape[0], 0:img.shape[1], :] = img[:, :, ::-1]      # RGB→BGR
    ap_out = os.path.join(a.out, 'aps_frame_frame.bin')
    canvas.tofile(ap_out)
    print(f'  aps_frame_frame.bin {os.path.getsize(ap_out):,} B (3840x2160 BGR)')

    roi = img[RY:RY + H, RX:RX + W, :]                              # RGB 原样
    ldr = os.path.join(a.out, 'ldr_golden_frame.bin')
    np.ascontiguousarray(roi).tofile(ldr)
    print(f'  ldr_golden_frame.bin {os.path.getsize(ldr):,} B ({roi.shape})')
    open(os.path.join(a.out, 'meta.txt'), 'w', encoding='utf-8').write(
        f'source_csv={os.path.basename(a.csv)}\ntmin={int(t.min())}\nT=10000\nrecords={len(t)}\n'
        f'hot_excluded={HOT}\nroi={RX},{RY},{W},{H}\n')


if __name__ == '__main__':
    main()
