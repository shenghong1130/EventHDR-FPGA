import os, numpy as np
D = r"D:\1.Project\3DGS\DVS_camera\data\frame"
src = np.frombuffer(open(os.path.join(D,"aps_frame.raw"),"rb").read(), dtype=np.uint8).reshape(2160,3840,3).astype(np.uint32)
dst = np.frombuffer(open(os.path.join(D,"aps_frame_resized.raw"),"rb").read(), dtype=np.uint8).reshape(720,1280,3)
blk = src.reshape(720,3,1280,3,3)                 # (oy, dy, ox, dx, ch)
s   = blk.sum(axis=(1,3))                          # (oy, ox, ch)
ref = dst.astype(np.uint32)

cand = {
  "floor  (s//9)":      s // 9,
  "round  ((s+4)//9)":  (s + 4) // 9,
}
for k, v in cand.items():
    d = (v != ref)
    print(f"    {k:20s}: 不符 {int(d.sum()):9d} / {ref.size}  ({100*(1-d.sum()/ref.size):.4f}% 符合)")
# ROI 区域单独统计（roi_x0=240, roi_y0=60, 800x600）
roi = (slice(60,660), slice(240,1040), slice(0,3))
v = (s + 4) // 9
d = (v[roi] != ref[roi])
print(f"    ROI 区(800x600)     : 不符 {int(d.sum()):9d} / {ref[roi].size}  ({100*(1-d.sum()/ref[roi].size):.4f}% 符合)")
# 9 格求和的最大值（判断位宽需求）
print("    9格和最大 =", int(s.max()), " 需 12 bit 宽 ✓ ;  +4 后最大 =", int(s.max())+4)
