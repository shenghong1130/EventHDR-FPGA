# -*- coding: utf-8 -*-
"""用他们的 events CSV（原始 1280x720 坐标）复算对齐后的 5-bin voxel，与其 npz 逐元素对比"""
import numpy as np
import csv, sys

D = r'D:\1.Project\3DGS\DVS_camera\fpga_preprocess_ip\tmp_hk'
N = sys.argv[1] if len(sys.argv) > 1 else '000001'
W_AL, H_AL = 1140, 642
X_SHIFT, Y_SHIFT = 1209, 39          # x_al = 1209 - x_raw ; y_al = y_raw - 39

d = np.load(f'{D}\\{N}.npz')
ref = d['voxel']                      # (5,642,1140)
t0 = int(d['window_start_us']); T = int(d['window_end_us']) - t0
excl = [tuple(map(int, p)) for p in d['excluded_pixels_xy']]

ts, xs, ys, ps = [], [], [], []
with open(f'{D}\\{N}_events.csv', newline='') as f:
    for row in csv.DictReader(f):
        ts.append(int(row['timestamp_us'])); xs.append(int(row['x']))
        ys.append(int(row['y']));            ps.append(int(row['polarity']))
t = np.array(ts, np.int64); xr = np.array(xs, np.int64)
yr = np.array(ys, np.int64); p = np.array(ps, np.float32)

inw = (t >= t0) & (t < t0 + T)
xa = X_SHIFT - xr; ya = yr - Y_SHIFT
inr = (xa >= 0) & (xa < W_AL) & (ya >= 0) & (ya < H_AL)
m = inw & inr
x, y, t, p = xa[m], ya[m], t[m], p[m]
print(f'{N}: CSV {len(ts):,} ⇒ 窗内+对齐范围内 {len(t):,}（他们 h5 记录 {int(d["source_event_count"]):,}）')

keep = np.ones(len(t), bool)
for (ex, ey) in excl:
    keep &= ~((x == ex) & (y == ey))
removed = int((~keep).sum())
x, y, t, p = x[keep], y[keep], t[keep], p[keep]
print(f'  去掉热点 {removed:,} ⇒ {len(t):,}（他们记录 {int(d["event_count"]):,}, removed {int(d["removed_event_count"]):,}）')

p = 2.0 * p - 1.0
u = 4.0 * (t - t0) / T
bl = np.floor(u).astype(np.int64); br = bl + 1
wr = u - bl; wl = 1.0 - wr

vox = np.zeros((5, H_AL, W_AL), np.float32)
for b, w in ((bl, wl), (br, wr)):
    ok = (b >= 0) & (b < 5)
    np.add.at(vox, (b[ok], y[ok], x[ok]), (p * w)[ok].astype(np.float32))

diff = np.abs(vox - ref)
print(f'  复算 vs npz: max|diff| = {diff.max():.3e}  >1e-5 的元素 {int((diff>1e-5).sum())}')
print(f'  非零元素 {int((vox!=0).sum()):,} / 参考 {int((ref!=0).sum()):,}   '
      f'峰值 我 {float(np.abs(vox).max()):.4f} / 他 {float(np.abs(ref).max()):.4f}')
if (diff > 1e-5).any():
    k = tuple(np.argwhere(diff > 1e-5)[0]); print(f'  首个差异 (bin,y,x)={k} 我={vox[k]:.6f} 他={ref[k]:.6f}')
