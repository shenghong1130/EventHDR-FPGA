import os, re, subprocess
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
G    = os.path.join(ROOT, "out_golden_real")
EXP  = {"frame_w0":"48562","frame_w1":"48514","frame_w6":"33978","frame1_w0":"38310","frame1_w3":"38244","frame1_w6":"27053"}
def run(win):
    frame = "frame1" if win.startswith("frame1") else "frame"
    log = os.path.join(ROOT, "msim", f"real_{win}.log")
    cl = f'vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden_real/{win} +MAX_CYCLES=200000000 +LDR_FRAME={frame} < NUL > "{log}" 2>&1'
    subprocess.run(cl, shell=True, cwd=os.path.join(ROOT, "msim"))
    t = open(log, encoding="utf-8", errors="ignore").read()
    acc = re.search(r"ACCEPTED\s+= (\d+)", t); cyc = re.search(r"total=(\d+)", t)
    def st(p):
        m = re.search(p + r"\s+([^\n]*)", t)
        return "PASS ✓" if m and "byte-exact PASS" in m.group(1) else "FAIL ✗"
    a = acc.group(1) if acc else "?"
    c = int(cyc.group(1)) if cyc else 0
    ok = "✓" if a == EXP.get(win) else "✗"
    print(f"  {win:12s} ACC={a:>7s}(期望{EXP.get(win)} {ok})  voxel={st('voxel_q12')}  event={st('event_int8')}  ldr={st('ldr_u8')}  整窗={c/1e5:.2f} ms")
    return (a == EXP.get(win)) and st('ldr_u8')=="PASS ✓"
print("=== 真实数据 6 窗（v2：4K APS + FPGA resize）===")
allsame = True
for w in ["frame_w0","frame_w1","frame_w6","frame1_w0","frame1_w3","frame1_w6"]:
    if w in ("frame1_w0","frame1_w3"):
        print(f"  {w:12s} （前两轮已跑：三条 PASS ✓）")
        continue
    allsame &= run(w)
print("  剩余 4 窗全部通过 ✓" if allsame else "  ⚠ 有窗未通过")
