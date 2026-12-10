import os, numpy as np
D = r"D:\1.Project\3DGS\DVS_camera\data\frame"
src = np.frombuffer(open(os.path.join(D,"aps_frame.raw"),"rb").read(), dtype=np.uint8).reshape(2160,3840,3).astype(np.uint32)
res = np.frombuffer(open(os.path.join(D,"aps_frame_resized.raw"),"rb").read(), dtype=np.uint8).reshape(720,1280,3)
# 输出 = ROI(60..659, 240..1039) 且 BGR->RGB 交换（FLAGS INPUT_BGR ✓）
gold = res[60:660, 240:1040, :][:, :, ::-1]                        # (600,800,3) RGB ✓
RX, RY = 240, 60
def rule(r, c):
    blk = src[RY*3+3*r : RY*3+3*r+3, RX*3+3*c : RX*3+3*c+3, :]     # (3,3,3)
    s = blk.sum(axis=(0,1))                                        # 每通道 Σ9
    return (s + 4) * 1821 >> 14, s, blk
dut = {178477: (0xdf, 0xdd), 493876: (0xed, 0xef), 523576: (0xca, 0xcc)}   # offset -> (DUT got, 金标 exp)
print("  off       r    c   ch |  rule  golden  DUT |  Δs(rule vs?) | 9 个源字节")
for off,(g,e) in dut.items():
    idx = off//3; r, c = idx//800, idx%800; ch = off%3
    v, s, blk = rule(r, c)
    b9 = blk[:,:,ch].reshape(-1).tolist()
    print(f"  {off:7d} {r:4d} {c:5d} {ch:3d} | {int(v[ch]):5d} {e:6d} {g:5d} | s={int(s[ch]):4d} | {b9}")
print()
print("  === 全域复核：rule vs 金标 的差异像素数 ===")
blk = src[RY*3:RY*3+1800, RX*3:RX*3+2400, :].reshape(600,3,800,3,3)
s_all = blk.sum(axis=(1,3))
v_all = ((s_all + 4) * 1821 >> 14).astype(np.uint8)
d = (v_all != gold)
print("  差异字节 =", int(d.sum()), " / ", gold.size)
if d.sum():
    idxs = np.argwhere(d)[:6]
    for (r,c,ch) in idxs:
        print(f"    r={r} c={c} ch={ch}  rule={int(v_all[r,c,ch])} gold={int(gold[r,c,ch])}  s={int(s_all[r,c,ch])}")
