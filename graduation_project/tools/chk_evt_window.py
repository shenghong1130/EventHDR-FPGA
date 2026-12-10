"""核对事件文件在给定窗口内的记录数（对应 IP 的 in_win 判据）。

用法： python tools/chk_evt_window.py <file> <t_end> <window_us> [nrec]
记录布局（小端，与 evt_reader 一致）：x@0 u16, y@2 u16, p@4 u8, pad@5-7, t@8 u64
"""
import struct
import sys

path = sys.argv[1]
t_end = int(sys.argv[2], 0)
win_us = int(sys.argv[3], 0)
nrec = int(sys.argv[4]) if len(sys.argv) > 4 else None

data = open(path, "rb").read()
total = len(data) // 16
if nrec is None:
    nrec = total

recs = [struct.unpack_from("<HHB3xQ", data, i * 16) for i in range(min(nrec, total))]  # (x,y,p,t)
ts = [r[3] for r in recs]
t0 = t_end - win_us
in_win = sum(1 for t in ts if t0 <= t < t_end)
in_win_roi = sum(1 for r in recs if t0 <= r[3] < t_end and 240 <= r[0] and 60 <= r[1])

print(f"file={path}")
print(f"总记录 {total}，检查 {len(recs)} 条")
print(f"t 范围 [{min(ts)}, {max(ts)}]  tmin={min(ts)}")
print(f"窗口 [{t0}, {t_end})  => 窗内 {in_win} 条，窗内且 ROI(x>=240,y>=60) {in_win_roi} 条")
print("前 8 条：")
for i, r in enumerate(recs[:8]):
    print(f"  idx={i} x={r[0]} y={r[1]} p={r[2]} t={r[3]} in_win={t0 <= r[3] < t_end}")
