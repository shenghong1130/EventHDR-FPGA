import io, os, subprocess, sys
ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
p = os.path.join(ROOT, "tools", "gen_acceptance.py"); s = io.open(p, encoding="utf-8").read()
old = '("功能缺口", "SKEW_US 未实现：端口与寄存器在，过滤逻辑未用（17 位无负载）→ 待修或明确取消")'
new = '("功能缺口", "无（v2 已收尾：SKEW_US 于 2026-10-16 **删除** ✓；三通路 + 4K resize 均逐字节 PASS ✓）")'
if old in s:
    io.open(p, "w", encoding="utf-8").write(s.replace(old, new)); print("  [patch] gen_acceptance.py 功能缺口行 → v2 ✓")
else:
    print("  [miss] 功能缺口行未命中 ⚠")
for g in ["gen_acceptance.py"]:
    r = subprocess.run([sys.executable, os.path.join(ROOT, "tools", g)], cwd=ROOT, capture_output=True)
    print(f"  [run] {g}: exit={r.returncode}")
# 尝试 print 变体（页面 → 静态打印 HTML，供 Word/浏览器转 PDF/PNG）
r = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "extract_svg_page.py")], cwd=ROOT, capture_output=True, text=True)
print(f"  [try] extract_svg_page.py: exit={r.returncode}  {(r.stdout or '')[-120:].strip()}  {(r.stderr or '')[-120:].strip()}")
