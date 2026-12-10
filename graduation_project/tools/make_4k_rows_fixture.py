import os, numpy as np
D = r"D:\1.Project\3DGS\DVS_camera\data\frame"
STRIDE, RX, RY = 11520, 240, 60
AH = 75                       # 覆盖到失败行 r=74（⇒ 输入行 180..404）
r_in0, r_in1 = 3*RY, 3*(RY+AH)          # 180 .. 405
size = r_in1*STRIDE                      # 4,665,600 B
buf = bytearray(size)                    # 前段为 0（TB 只读 180..404 行 ✓）
src = np.frombuffer(open(os.path.join(D,"aps_frame.raw"),"rb").read(), dtype=np.uint8).reshape(2160,3840,3)
raw = np.ascontiguousarray(src[r_in0:r_in1]).tobytes()
buf[r_in0*STRIDE : r_in1*STRIDE] = raw
out = os.path.join("msim","sim4k","aps_rows_0000.bin")
open(out,"wb").write(bytes(buf))
print("  fixture:", out, len(buf), "B  (行", r_in0, "..", r_in1-1, ")")
print("  失败像素对应的输入行: r=74 -> 402..404 ✓ 已含 ✓")
