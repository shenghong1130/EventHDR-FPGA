# -*- coding: utf-8 -*-
"""确认热像素：位置/极性/事件率/与正常像素对比；并算出 int8 量化的"非零门槛" """
import numpy as np

D = 'out_golden_real/frame_w0'
roi = (240, 60, 800, 600)
W, BINS = 800, 5
t0, T = 2786335, 10000

ev = np.fromfile(f'{D}/events_event2d.bin', dtype=np.uint8).reshape(-1, 16)
x = ev[:, 0].astype(np.uint16) | (ev[:, 1].astype(np.uint16) << 8)
y = ev[:, 2].astype(np.uint16) | (ev[:, 3].astype(np.uint16) << 8)
p = ev[:, 4]
t = ev[:, 8:].copy().view(np.uint64).ravel()
inw = (t >= t0) & (t < t0 + T)
x, y, p, t = x[inw], y[inw], p[inw], t[inw]
inroi = (x >= roi[0]) & (x < roi[0] + roi[2]) & (y >= roi[1]) & (y < roi[1] + roi[3])
x, y, p, t = x[inroi], y[inroi], p[inroi], t[inroi]

xg = x.astype(np.int64) - roi[0]
yg = y.astype(np.int64) - roi[1]
key = yg * W + xg
uk, cnt = np.unique(key, return_counts=True)
o = np.argsort(cnt)[::-1]
print(f'ROI 内事件 {len(x):,}，涉及像素 {len(uk):,}')
print('\n[事件最多的 8 个像素]')
for k in o[:8]:
    px, py = uk[k] % W, uk[k] // W
    m = key == uk[k]
    print(f'  (x={px:>3d}, y={py:>3d}) : {cnt[k]:>6,} 事件  '
          f'占 {100*cnt[k]/len(x):5.1f}%  p=1 占比 {100*(p[m]==1).mean():5.1f}%')

top1 = uk[o[0]]
m = key == top1
tt = np.sort(t[m].astype(np.int64))
dt = np.diff(tt)
print(f'\n[热像素 (x={top1 % W}, y={top1 // W}) 细节]')
print(f'  事件数 {m.sum():,}（窗内 {T} us ⇒ {m.sum()/(T/1e6)/1e6:.2f} M events/s）')
print(f'  极性别: p=1 {100*(p[m]==1).mean():.1f}% / p=0 {100*(p[m]==0).mean():.1f}%')
print(f'  事件间隔 dt: 中位 {np.median(dt):.0f} us, 均值 {dt.mean():.1f} us, '
      f'最小 {dt.min()} us, 标准差 {dt.std():.1f} us')
print(f'  其余像素平均事件数 {(len(x)-m.sum())/(len(uk)-1):.2f}')

# int8 量化门槛
M = 45175851
thr = M / 254.0
print(f'\n[int8 量化门槛] M = {M:,}（Q12，= {M/4096:.1f} 个事件当量）')
print(f'  要出现 |q|>=1，需 |V| >= M/254 = {thr:,.0f} Q12 = {thr/4096:.1f} 个事件当量')
print(f'  热像素该元素 = {M/4096:.0f} 个事件当量 ⇒ 非零 ✓')
print(f'  普通元素 p99.9 ≈ 4,094 Q12 = {4094/4096:.2f} 个事件当量 ⇒ 量化成 0 ✓')
print(f'  INT32 上限 = 2^31 = 2,147,483,648 Q12 = {2**31/4096:,.0f} 个事件当量（远未达到）')
