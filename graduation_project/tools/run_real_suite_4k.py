import os, glob, re, subprocess, sys
import numpy as np
DATA = r"D:\1.Project\3DGS\DVS_camera\data"
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
G    = os.path.join(ROOT, "out_golden_real")
def prep(win):
    d = os.path.join(G, win)
    aps = glob.glob(os.path.join(d, "aps_frame_*.bin"))
    if not aps: return None
    frame = re.sub(r"^aps_frame_|\.bin$", "", os.path.basename(aps[0]))
    src = os.path.join(DATA, frame, "aps_frame.raw")
    res = os.path.join(DATA, frame, "aps_frame_resized.raw")
    if not (os.path.exists(src) and os.path.exists(res)):
        print(f"  [SKIP] {win}: 缺 {frame}/aps_frame.raw 或 resized ✗"); return None
    # 4K 输入
    with open(src, "rb") as f: raw = f.read()
    with open(aps[0], "wb") as f: f.write(raw)
    # ROI + BGR->RGB 金标
    r = np.frombuffer(open(res, "rb").read(), dtype=np.uint8).reshape(720, 1280, 3)
    roi = np.ascontiguousarray(r[60:660, 240:1040, :][:, :, ::-1])
    lg = glob.glob(os.path.join(d, "ldr_golden_*.bin"))
    if not lg: print(f"  [WARN] {win}: 无 ldr_golden_*.bin ✗"); return None
    with open(lg[0], "wb") as f: f.write(roi.tobytes())
    print(f"  [PREP] {win:14s} frame={frame:8s} 4K={len(raw)/1e6:.2f}MB 金标={roi.size/1e6:.2f}MB ✓")
    return (win, frame)

def run(win, frame):
    log = os.path.join(ROOT, "msim", f"real_{win}.log")
    cl = f'vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/{win} +MAX_CYCLES=200000000 +LDR_FRAME={frame} < NUL > "{log}" 2>&1'
    subprocess.run(cl, shell=True, cwd=os.path.join(ROOT, "msim"))
    t = open(log, encoding="utf-8", errors="ignore").read()
    acc = re.search(r"ACCEPTED\s+= (\d+)", t)
    pcs = re.findall(r"\[perf\] phase cycles[^\n]*", t)
    cyc = re.search(r"total=(\d+)", pcs[0]) if pcs else None
    v = re.search(r"voxel_q12\s+(\S+ ?\S*)", t)
    e = re.search(r"event_int8\s+(\S+ ?\S*)", t)
    l = re.search(r"ldr_u8\s+(\S+ ?\S*)", t)
    def st(m):
        if not m: return "? ✗"
        s = m.group(1).strip()
        return "PASS ✓" if "byte-exact PASS" in s else "FAIL ✗"
    print(f"  [RUN ] {win:14s} ACC={acc.group(1) if acc else '?':>7s}  voxel={st(v)}  event={st(e)}  ldr={st(l)}  total={int(cyc.group(1))/1e6:.2f}M 拍 ({(int(cyc.group(1))/1e5):.2f} ms)" if cyc else f"  [RUN ] {win}: 无 phase 行 ✗")
    return (win, acc.group(1) if acc else None, st(l))

wins = sorted([d for d in os.listdir(G) if os.path.isdir(os.path.join(G, d)) and d != "__pycache__"])
print("=== ① 全部换 v2（4K）口径 ===")
todo = [x for x in (prep(w) for w in wins) if x]
print(f"  共 {len(todo)} 个窗就绪 ✓")
print("=== ② 跑第 2 个窗验证流程 ===")
if len(todo) >= 2:
    run(*todo[1])
