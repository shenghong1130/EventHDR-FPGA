# -*- coding: utf-8 -*-
"""按"t_end = 曝光结束"重建用例：复制事件/APS/LDR，按新窗口生成 voxel/int8 金标
用法: python tools/new_window_case.py <src_case> <dst_case> <t_end_us> [hot_x,hot_y]
"""
import os, shutil, subprocess, sys
import numpy as np

src, dst, t_end = sys.argv[1], sys.argv[2], int(sys.argv[3])
hot = sys.argv[4] if len(sys.argv) > 4 else ''
T = 10000
os.makedirs(dst, exist_ok=True)

for f in ('events_event2d.bin', 'aps_frame_frame.bin', 'ldr_golden_frame.bin'):
    shutil.copyfile(os.path.join(src, f), os.path.join(dst, f))

ev = os.path.join(dst, 'events_event2d.bin')
raw = np.fromfile(ev, dtype=np.uint8).reshape(-1, 16)
n = len(raw)
t = raw[:, 8:].copy().view(np.uint64).ravel().astype(np.int64)
x = raw[:, 0].astype(np.int64) | (raw[:, 1].astype(np.int64) << 8)
y = raw[:, 2].astype(np.int64) | (raw[:, 3].astype(np.int64) << 8)

t0 = t_end - T
inw = (t >= t0) & (t < t_end)
inr = (x >= 240) & (x < 1040) & (y >= 60) & (y < 660)
print(f'{os.path.basename(dst)}: 文件 {n:,} 条 t=[{t.min()},{t.max()}]  '
      f'新窗 [{t0},{t_end}) 窗内 {int(inw.sum()):,}  ROI内 {int((inw & inr).sum()):,}')

gen_src = ev
if hot:
    hx, hy = [int(v) for v in hot.split(',')]
    keep = ~((x == 240 + hx) & (y == 60 + hy))
    gen_src = os.path.join(dst, 'events_hot_filtered.bin')
    raw[keep].tofile(gen_src)
    print(f'  热点 ({hx},{hy}) 剔除 {int((~keep).sum()):,} 条')

subprocess.run([sys.executable, 'tools/gen_q12_golden.py', '--events', gen_src,
                '--t0', str(t0), '--out', dst, '--name', os.path.basename(dst),
                '--round', 'even'], check=True)
open(os.path.join(dst, 'meta.txt'), 'w', encoding='utf-8').write(
    f't_end_us={t_end}\nT={T}\nt0_us={t0}\nrecords={n}\nhot={hot}\n')
