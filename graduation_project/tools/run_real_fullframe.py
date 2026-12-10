import os, shutil, re, subprocess
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
DATA = r"D:\1.Project\3DGS\DVS_camera\data"
G    = os.path.join(ROOT, "out_golden_real")
IDX  = {"frame_w0":0, "frame_w1":1, "frame_w6":6, "frame1_w0":0, "frame1_w3":3, "frame1_w6":6}
# ① 换成**全帧**事件流（PS 口径 ✓）
for w, n in IDX.items():
    fr = "frame1" if w.startswith("frame1") else "frame"
    src = os.path.join(DATA, fr, "dvs_events.bin")
    dst = os.path.join(G, w, "events_event2d.bin")
    if os.path.exists(src):
        shutil.copyfile(src, dst)
        print(f"  [PREP] {w:11s} 全帧 {os.path.getsize(dst)//16:7d} 条 ✓ (WIN_IDX={n})")
print("  === 先跑 2 个窗验证机制（帧首 w0 / 帧中 w3）===")
for w in ["frame1_w0", "frame1_w3"]:
    n = IDX[w]
    log = os.path.join(ROOT, "msim", f"ff_{w}.log")
    cl = (f'vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/{w} '
          f'+MAX_CYCLES=200000000 +LDR_FRAME={"frame1"} +WIN_IDX={n} < NUL > "{log}" 2>&1')
    subprocess.run(cl, shell=True, cwd=os.path.join(ROOT, "msim"))
    t = open(log, encoding="utf-8", errors="ignore").read()
    acc = re.search(r"ACCEPTED\s+= (\d+)", t); dr = re.search(r"DROPPED\s+= (\d+)", t)
    pcs = re.search(r"phase cycles[^\n]*", t); tot = re.search(r"total=(\d+)", pcs.group(0)) if pcs else None
    ev  = re.search(r"evt=(\d+)", pcs.group(0)) if pcs else None
    def st(p):
        m = re.search(p + r"\s+([^\n]*)", t)
        return "PASS ✓" if m and "byte-exact PASS" in m.group(1) else "FAIL ✗"
    print(f"  [{w}] ACC={acc.group(1) if acc else '?'} DROP={dr.group(1) if dr else '?'} "
          f"evt={ev.group(1) if ev else '?'} 整窗={(int(tot.group(1))/1e5) if tot else 0:.2f}ms  "
          f"voxel={st('voxel_q12')} event={st('event_int8')} ldr={st('ldr_u8')}")
    m = re.search(r"t_end = (\d+)", t)
    if m: print(f"      t_end={m.group(1)} ✓")
