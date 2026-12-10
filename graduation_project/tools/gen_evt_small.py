"""生成一份**小规模、t 以 µs 为单位**的事件数据，供板级 TB 做数据级校验。

记录布局（16 B，小端，与 evt_reader 一致）：
    x@0 u16, y@2 u16, p@4 u8, pad@5-7, t@8 u64（单位 µs）

设计约定（与 TB 的窗口参数配套）：
    · t 从 0 开始、每条 +1 µs、严格单调 ⇒ 跨度为 nrec-1 µs
    · 坐标落在 ROI 内：x ∈ [240, 1039]、y ∈ [60, 659]（ROI=0x003C00F0，输出 800×600）
    · 因此 **全部记录都应被接受**（ACCEPTED == nrec）

用法：
    python tools/gen_evt_small.py out_golden/evt_small_512.bin 512
"""
import struct
import sys

path = sys.argv[1] if len(sys.argv) > 1 else "out_golden/evt_small_512.bin"
n = int(sys.argv[2]) if len(sys.argv) > 2 else 512

ROI_X0, ROI_Y0 = 240, 60
OUT_W, OUT_H = 800, 600

with open(path, "wb") as f:
    for i in range(n):
        x = ROI_X0 + (i * 37) % OUT_W          # 240 .. 1039
        y = ROI_Y0 + (i * 53) % OUT_H          # 60 .. 659
        p = i & 1
        t = i                                  # µs，严格单调
        f.write(struct.pack("<HHB3xQ", x, y, p, t))

print(f"wrote {path}: {n} 条 × 16 B = {n*16} B")
print(f"t 范围 [0, {n-1}] µs（跨度 {(n-1)/1000.0:.3f} ms）")
print(f"坐标 x∈[{ROI_X0}, {ROI_X0+OUT_W-1}]，y∈[{ROI_Y0}, {ROI_Y0+OUT_H-1}] ⇒ 全部在 ROI 内")
