"""检查事件 bin 前 N 条记录的时间戳单调性（用于定位 ERROR_CODE=4）。

记录布局（小端）：x@0 u16, y@2 u16, p@4 u8, pad@5-7, t@8 u64
用法： python tools/chk_evt_monotonic.py out_golden/events_event2d.bin 500
"""
import struct
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "out_golden/events_event2d.bin"
n = int(sys.argv[2]) if len(sys.argv) > 2 else 500

with open(path, "rb") as f:
    data = f.read(n * 16)

prev = -1
bad = []
recs = []
for i in range(len(data) // 16):
    x, y, p, t = struct.unpack_from("<HHB3xQ", data, i * 16)
    recs.append((i, x, y, p, t))
    if t < prev:
        bad.append((i, prev, t, x, y))
    prev = t

print(f"file={path} 检查前 {len(recs)} 条")
print(f"非单调（t 下降）个数 = {len(bad)}")
for b in bad[:8]:
    print(f"  idx={b[0]} t_prev={b[1]} t={b[2]} x={b[3]} y={b[4]}")
print("records 124..134:")
for r in recs[124:135]:
    print(f"  idx={r[0]} x={r[1]} y={r[2]} p={r[3]} t={r[4]}")
