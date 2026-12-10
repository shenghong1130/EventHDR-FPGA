import os
D  = r"D:\1.Project\3DGS\DVS_camera\data\frame"
src = open(os.path.join(D, "aps_frame.raw"), "rb").read()
dst = open(os.path.join(D, "aps_frame_resized.raw"), "rb").read()
W_IN, H_IN = 3840, 2160
W_OUT, H_OUT = 1280, 720
C = 3
print("  src =", len(src), "B  (期望", W_IN*H_IN*C, ")   dst =", len(dst), "B  (期望", W_OUT*H_OUT*C, ")")

def r_floor(s):  return s // 9
def r_round(s):  return (s + 4) // 9
def r_ceil(s):   return -((-s) // 9)

def opencv_2pass(y, x, ch):
    # 11-bit 定点、逐通道：先横向(3 taps, coef=round(1024/3)=341) 再纵向
    hs = []
    for dy in range(3):
        acc = 0
        base = ((y + dy) * W_IN + x) * C + ch
        for dx in range(3):
            acc += src[base + dx * C]
        hs.append((acc * 341 + 1024) >> 11)
    acc = sum(hs)
    return (acc * 341 + 1024) >> 11

RULES = {"floor": r_floor, "round": r_round, "ceil": r_ceil}

# 采样：ROI 输出行/列（roi_x0=240, roi_y0=60）
r0, c0, nr, nc = 60, 240, 8, 40
bad = {k: 0 for k in RULES}; bad2 = 0; tot = 0
for r in range(r0, r0 + nr):
    for c in range(c0, c0 + nc):
        refs = [dst[(r * W_OUT + c) * C + ch] for ch in range(C)]
        for ch in range(C):
            s = 0
            for dy in range(3):
                base = ((3 * r + dy) * W_IN + 3 * c) * C + ch
                for dx in range(3):
                    s += src[base + dx * C]
            tot += 1
            for k, f in RULES.items():
                if f(s) != refs[ch]: bad[k] += 1
            if opencv_2pass(3 * r, 3 * c, ch) != refs[ch]: bad2 += 1
print("  样本 =", tot, "  (ROI 输出起点 60,240 → 输入 3x)")
for k in RULES:
    print(f"    {k:6s} : 不符 {bad[k]:5d}/{tot}  符合率 {100*(tot-bad[k])/tot:6.2f}%")
print(f"    opencv_2pass(11bit) : 不符 {bad2:5d}/{tot}  符合率 {100*(tot-bad2)/tot:6.2f}%")
