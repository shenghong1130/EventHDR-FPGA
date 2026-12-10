import os, shutil, re, subprocess
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
DATA = r"D:\1.Project\3DGS\DVS_camera\data"
G    = os.path.join(ROOT, "out_golden_real")
IDX  = {"frame1_w0":0, "frame1_w3":3}
for w, n in IDX.items():
    fr = "frame1"
    shutil.copyfile(os.path.join(DATA, fr, "dvs_events.bin"), os.path.join(G, w, "events_event2d.bin"))
    print(f"  [PREP] {w}: 全帧 {os.path.getsize(os.path.join(G,w,'events_event2d.bin'))//16} 条 ✓ WIN_IDX={n}")
print("  === seek 关闭（默认）：先验功能正确性 ===")
for w, n in IDX.items():
    log = os.path.join(ROOT, "msim", f"ns_{w}.log")
    cl = (f'vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/{w} '
          f'+MAX_CYCLES=300000000 +LDR_FRAME=frame1 +WIN_IDX={n} < NUL > "{log}" 2>&1')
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
