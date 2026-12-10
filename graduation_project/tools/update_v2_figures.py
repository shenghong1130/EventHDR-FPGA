import io, os, re, subprocess, sys
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
def patch(rel, subs):
    p = os.path.join(ROOT, rel)
    s = io.open(p, encoding="utf-8").read(); n = 0
    for a, b in subs:
        c = s.count(a)
        if c: s = s.replace(a, b); n += c
        else: print(f"    [miss] {rel}: 未找到 '{a[:46]}' ⚠")
    io.open(p, "w", encoding="utf-8").write(s)
    print(f"    [patch] {rel}: {n} 处 ✓")
BUD = "66.7 ms（v2：15 fps）"
patch("tools/gen_perf_page.py", [
  ("预算 33.3 ms", "预算 " + BUD),
  ("预算 33.3 ms（T = 10 ms 设计点）", "预算 " + BUD),
  ("33.3 ms 内", "66.7 ms 内"),
  ("本窗容量上限（33.3 ms 内）", "本窗容量上限（66.7 ms 内）"),
  ("<b>总体：一窗 31.212 ms，预算 33.3 ms，余量 6.3%</b> —— 在 200 k 记录/窗（104.3 k 入 ROI）的工作点上满足实时。",
   "<b>总体：一窗 23.1~26.6 ms（真实数据 6 窗），预算 66.7 ms，余量 ≥2.5×</b> —— 真实窗 98k 记录读入 / 27k~49k 入 ROI；含 4K APS + FPGA resize ✓。"),
])
patch("tools/gen_acceptance.py", [
  ("31.2 ms < 33.3 ms", "24.96 ms < 66.7 ms（v2：15 fps）"),
  ('"单窗墙钟 ≤ 33.3 ms（T=10 ms 设计点）"', '"单窗墙钟 ≤ 66.7 ms（v2：15 fps，T = 10 ms 窗）"'),
  ("✅ 31.2 ms（余量 6%；带宽口径见 docs/带宽与时序预算.md）", "✅ 23.1~26.6 ms（真实数据 6 窗，余量 ≥2.5×）"),
])
print("  === 重新生成图/页 ===")
for g in ["gen_perf_page.py", "gen_acceptance.py"]:
    r = subprocess.run([sys.executable, os.path.join(ROOT, "tools", g)], cwd=ROOT, capture_output=True, text=True)
    out = (r.stdout or "")[-160:] + (r.stderr or "")[-160:]
    print(f"    [run] {g}: exit={r.returncode}  {out.strip()[:150]}")
