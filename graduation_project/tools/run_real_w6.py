import os, re, subprocess
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
for w, n in [("frame_w6",6), ("frame1_w6",6), ("frame_w0",0)]:
    fr = "frame1" if w.startswith("frame1") else "frame"
    log = os.path.join(ROOT, "msim", f"L_{w}.log")
    cl = (f'vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/{w} '
          f'+MAX_CYCLES=300000000 +LDR_FRAME={fr} +WIN_IDX={n} < NUL > "{log}" 2>&1')
    subprocess.run(cl, shell=True, cwd=os.path.join(ROOT, "msim"))
    t = open(log, encoding="utf-8", errors="ignore").read()
    acc = re.search(r"ACCEPTED\s+= (\d+)", t); dr = re.search(r"DROPPED\s+= (\d+)", t)
    pcs = re.search(r"phase cycles[^\n]*", t); tot = re.search(r"total=(\d+)", pcs.group(0)) if pcs else None
    ev  = re.search(r"evt=(\d+)", pcs.group(0)) if pcs else None
    to  = "TIMEOUT ✗" if "timeout" in t.lower() else "ok ✓"
    def st(p):
        m = re.search(p + r"\s+([^\n]*)", t)
        return "PASS ✓" if m and "byte-exact PASS" in m.group(1) else "FAIL ✗"
    print(f"  [{w:11s}] {to} ACC={acc.group(1) if acc else '?'} DROP={dr.group(1) if dr else '?'} "
          f"evt={ev.group(1) if ev else '?'} 整窗={(int(tot.group(1))/1e5) if tot else 0:.2f}ms "
          f"voxel={st('voxel_q12')} event={st('event_int8')} ldr={st('ldr_u8')}")
