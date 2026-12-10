# -*- coding: utf-8 -*-
"""把我们的 Q12 金标（= 板上逐字节一致的那份）映射到他们的对齐坐标，与他们的 npz 比"""
import numpy as np

OURS = r'out_hk/f000001/voxel_q12_hwc.bin'
NPZ = r'tmp_hk/000001.npz'
H, W, BINS = 600, 800, 5
RX, RY = 240, 60
X_SHIFT, Y_SHIFT = 1209, 39          # x_al = 1209 - x_raw ; y_al = y_raw - 39

ours = np.fromfile(OURS, dtype=np.int32).reshape(H, W, BINS)
ref = np.load(NPZ)['voxel']          # (5,642,1140) float32
print(f'ours {ours.shape} int32 (Q12, 4096/event)   theirs {ref.shape} float32')

# ours[j,i] ↔ theirs[y_al = RY+j-Y_SHIFT, x_al = X_SHIFT-(RX+i)]
yal0 = RY - Y_SHIFT; yal1 = yal0 + H
xal_last = X_SHIFT - RX              # 对应 i=0
xal_first = X_SHIFT - (RX + W - 1)   # 对应 i=W-1
sub = ref[:, yal0:yal1, xal_first:xal_last + 1][:, :, ::-1]   # 转成我们的 x 方向
sub = sub.transpose(1, 2, 0)         # (H,W,5)
print(f'theirs 子区 {sub.shape}  y_al[{yal0},{yal1})  x_al[{xal_first},{xal_last}] (已镜像)')

ours_f = ours.astype(np.float64) / 4096.0
d = np.abs(ours_f - sub)
nz = sub != 0
print(f'\n可比元素 {int(nz.sum()):,}   max|diff| = {d.max():.3e}   均值 = {d[nz].mean():.3e}')
for tol in (1e-6, 1e-5, 1e-4, 1e-3, 5e-3):
    print(f'  |diff| > {tol:.0e} : {int((d > tol).sum()):,} 个元素 '
          f'({100*(d > tol).sum()/d.size:.4f}%)')
print(f'\n峰值  我们 {np.abs(ours_f).max():.4f} / 他们 {np.abs(sub).max():.4f}')
k = np.unravel_index(np.argmax(d), d.shape)
print(f'最大差异处 (y,x,bin)={k}  我们 {ours_f[k]:.5f}  他们 {sub[k]:.5f}')
print(f'元素总和  我们 {ours_f.sum():.2f} / 他们 {sub.sum():.2f} (event 当量)')
