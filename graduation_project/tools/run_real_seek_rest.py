import os, shutil, re, subprocess
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
DATA = r"D:\1.Project\3DGS\DVS_camera\data"
G = os.path.join(ROOT, "out_golden_real")
W = {"frame_w0":0, "frame_w1":1, "frame_w6":6, "frame1_w6":6}
EXP = {"frame_w0":"48562", "frame_w1":"48514", "frame_w6":"33978", "frame1_w6":"27053"}
for w, n in W.items():
    fr = "frame1" if w.startswith("frame1") else "frame"
    shutil.copyfile(os.path.join(DATA, fr, "dvs_events.bin"), os.path.join(G, w, "events_event2d.bin"))
print("=== 剩余 4 窗（全帧 + seek ON）===")
for w, n in W.items():
    fr = "frame1" if w.startswith("frame1") else "frame"
    log = os.path.join(ROOT, "msim", f"sk_{w}.log")
    cl = (f'vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/{w} '
          f'+MAX_CYCLES=300000000 +LDR_FRAME={fr} +WIN_IDX={n} < NUL > "{log}" 2>&1')
    subprocess.run(cl, shell=True, cwd=os.path.join(ROOT, "msim"))
    t = open(log, encoding="utf-8", errors="ignore").read()
    acc = re.search(r"ACCEPTED\s+= (\d+)", t)
    pcs = re.search(r"phase cycles[^\n]*", t); tot = re.search(r"total=(\d+)", pcs.group(0)) if pcs else None
    ev  = re.search(r"evt=(\d+)", pcs.group(0)) if pcs else None
    def st(p):
        m = re.search(p + r"\s+([^\n]*)", t)
        return "PASS ✓" if m and "byte-exact PASS" in m.group(1) else "FAIL ✗"
    a = acc.group(1) if acc else "?"
    print(f"  [{w:10s}] ACC={a:>6s}(期望{EXP[w]} {'✓' if a==EXP[w] else '✗'}) evt={ev.group(1) if ev else '?':>8s} "
          f"整窗={(int(tot.group(1))/1e5) if tot else 0:6.2f}ms  voxel={st('voxel_q12')} event={st('event_int8')} ldr={st('ldr_u8')}")
