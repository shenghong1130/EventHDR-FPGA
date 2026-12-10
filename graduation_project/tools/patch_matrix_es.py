# 给 run_matrix.py 增加 E 档（合规从机自测）与 S 档（随机反压/延迟压力）
import io

# 1) 自测 do 文件
io.open('msim/run_slv.do', 'w', encoding='ascii', newline='').write(
    "run -all\nquit -f\n")

P = 'tools/run_matrix.py'
s = io.open(P, encoding='utf-8').read()

NEW = '''
def stage_E():
    """E 档：合规 AXI4 从机独立自测（不接 DUT）"""
    print("=== E 从机自测 ===")
    r = subprocess.run("vlog -sv -work work +incdir+../rtl/rtl "
                       "../rtl/tb/axi_slv_ram.sv ../rtl/tb/tb_axi_slv_selfcheck.sv",
                       shell=True, cwd=MSIM, capture_output=True, text=True, errors="ignore")
    t = vsim("run_slv.do", "", "mx_E.log")
    m = re.search(r"\\[st\\] SUMMARY pass=(\\d+) fail=(\\d+)", t)
    if not m:
        print("  [selfcheck] ✗ 未拿到 SUMMARY")
        return False
    p, f = int(m.group(1)), int(m.group(2))
    ok = (f == 0 and p >= 7)
    print(f"  [selfcheck] pass={p} fail={f}  {'✓' if ok else '✗ 期望 fail=0 且 pass>=7'}")
    return ok


def stage_S():
    """S 档：随机反压/延迟组合下的功能压力（结果必须与反压无关）"""
    print("=== S 压力档 ===")
    combos = [
        ("W_GAP3",  "+DDR_W_GAP=3"),
        ("R_GAP3",  "+DDR_R_GAP=3 +DDR_B_GAP=2"),
        ("AWAR_GAP", "+DDR_AW_GAP=2 +DDR_AR_GAP=2"),
    ]
    ok = True
    for tag, extra in combos:
        vlog("")
        t = vsim("work.tb_efhi_preprocess.do", "", f"mx_S_{tag}.log") if False else None
        # 与 A 档同样方式跑主用例
        t = vsim("run.do", f"+GOLDEN_DIR=../out_golden +MAX_CYCLES=60000000 +LDR_FRAME=0000 {extra}",
                 f"mx_S_{tag}.log")
        acc = stat(t, "ACCEPTED", r"ACCEPTED\\s*=\\s*(\\d+)")
        p = len(re.findall(r"byte-exact PASS", t))
        good = (str(acc) == "104303" and p == 3)
        ok &= good
        print(f"  [{tag:9s}] ACC={acc} PASS={p}  {'✓' if good else '✗ 期望 104303/3'}")
    return ok


'''

anchor = 'if __name__ == "__main__":'
assert anchor in s
s = s.replace(anchor, NEW + anchor)

s = s.replace('''    if arg in ("D", "ALL"):
        res["D"] = stage_D()''',
'''    if arg in ("D", "ALL"):
        res["D"] = stage_D()
    if arg in ("E", "ALL"):
        res["E"] = stage_E()
    if arg in ("S", "ALL"):
        res["S"] = stage_S()''')

s = s.replace('for k in ["A", "B", "C", "D"]:', 'for k in ["A", "B", "C", "D", "E", "S"]:')

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('matrix extended with E/S')
