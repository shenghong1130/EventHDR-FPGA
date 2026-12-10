import io, os, re, subprocess, sys
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
def rd(p): return io.open(os.path.join(ROOT, p), encoding="utf-8").read()
def wr(p, s): io.open(os.path.join(ROOT, p), "w", encoding="utf-8").write(s)

# ① gen_perf_page.py：残留 33.3 / 31.212
p = "tools/gen_perf_page.py"; s = rd(p); n = 0
for a, b in [("33.3 ms", "66.7 ms（v2：15 fps）"), ("33.3ms", "66.7ms"), ("预算 33.3", "预算 66.7"),
             ("31.212 ms", "24.96 ms"), ("31.212ms", "24.96ms")]:
    c = s.count(a)
    if c: s = s.replace(a, b); n += c
wr(p, s); print(f"  [patch] {p}: {n} 处 ✓")
rest = [l.strip()[:96] for l in s.splitlines() if "33.3" in l]
print("  残留 33.3：", rest[:3] if rest else "无 ✓")

# ② gen_design_docx.js：删 SKEW_US 寄存器行
p = "tools/gen_design_docx.js"; s = rd(p); n = 0
c = s.count('["0x84", "SKEW_US", "RW", "乱序余量（默认 0，预留）"],')
if c: s = s.replace('["0x84", "SKEW_US", "RW", "乱序余量（默认 0，预留）"],',
                    '["0x84", "—", "—", "空置（v2 已删除原 SKEW_US）"],'); n += c
c2 = s.count("SKEW（ctrl_regs）")
if c2: s = s.replace("SKEW（ctrl_regs）", "（ctrl_regs）"); n += c2
wr(p, s); print(f"  [patch] {p}: {n} 处 ✓  残留 SKEW=", s.count("SKEW_US"))

# ③ gen_if_map.py：skew_ 分组
p = "tools/gen_if_map.py"; s = rd(p); n = 0
c = s.count(r'^(window_|skew_)')
if c: s = s.replace(r'^(window_|skew_)', r'^(window_)'); n += c
c2 = s.count("t0 / T / 乱序余量（只读参数）")
if c2: s = s.replace("t0 / T / 乱序余量（只读参数）", "t0（=t_end−T 由 IP 自算）/ T"); n += c2
wr(p, s); print(f"  [patch] {p}: {n} 处 ✓")

# ④ 重新生成
print("  === 重生成 ===")
for g in ["gen_perf_page.py", "gen_acceptance.py", "gen_if_map.py"]:
    r = subprocess.run([sys.executable, os.path.join(ROOT, "tools", g)], cwd=ROOT, capture_output=True, text=True)
    print(f"    [run] {g}: exit={r.returncode}")
env = dict(os.environ, DOCX_NAME="EFHI-03_预处理IP_设计文档_v3.docx", NODE_PATH=subprocess.run(["npm","root","-g"],capture_output=True,text=True,shell=True).stdout.strip())
r = subprocess.run(["node", os.path.join(ROOT, "tools", "gen_design_docx.js")], cwd=ROOT, env=env, capture_output=True, text=True)
print(f"    [run] gen_design_docx.js: exit={r.returncode}  {(r.stdout or '').strip()[-90:]}")
# ⑤ 探明页图渲染路径
print("  === 页图(PNG/PDF)渲染路径探查 ===")
for p in ["tools/gen_perf_page.py", "tools/gen_acceptance.py", "tools/extract_svg_page.py"]:
    t = rd(p)
    hits = [l.strip()[:100] for l in t.splitlines() if re.search(r"png|pdf|playwright|chromium|screenshot|page\.goto", l, re.I)]
    print(f"    [{p}] {len(hits)} 处：", hits[:3])
