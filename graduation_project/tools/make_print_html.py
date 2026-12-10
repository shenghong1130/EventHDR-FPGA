#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
make_print_html.py —— 给深色主题的 HTML 报告注入"浅色打印样式"，产出 *_print.html
（用于嵌入 Word 设计文档：深色底在打印/Word 里读不清）

用法：python tools/make_print_html.py artifacts/acceptance.html [artifacts/if-groups.html ...]
输出：artifacts/<name>_print.html
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

LIGHT = """
<style id="print-light">
* { color-scheme: light !important; }
html, body { background: #ffffff !important; color: #1f2328 !important; }
h1, h2, h3 { color: #1f2328 !important; }
h1 small, .note, .legend, .role, .more, .cnt, .bhdr, .bttl, .sub, .gl { color: #57606a !important; }
.note code, .cell code, code { background: #f6f8fa !important; color: #0550ae !important; }
.diagram, .card { background: #f9fbfd !important; border-color: #d0d7de !important; }
.badge { background: #eff2f5 !important; color: #59636e !important; }
table { background: #ffffff !important; }
th { color: #57606a !important; border-bottom-color: #d0d7de !important; }
td { border-bottom-color: #eaeef2 !important; }
td.g { color: #0550ae !important; }
td.f { color: #1f2328 !important; }
td.p { color: #7a4f01 !important; }
/* 签核页 SVG 图元 */
.bx { fill: #ffffff !important; stroke: #c8d1da !important; }
.bnd { stroke: #b9c4ce !important; }
.ttl { fill: #1f2328 !important; }
.edge { stroke: #0969da !important; }
.edgecfg { stroke: #8c959f !important; }
.lbl { fill: #116329 !important; }
.bdg { fill: #0969da !important; }
/* 其它可能出现的深色类 */
.k-hdr, .hdr, .head { background: #f0f3f6 !important; color: #1f2328 !important; }
pre, .code { background: #f6f8fa !important; color: #1f2328 !important; }
</style>
"""


def main():
    if len(sys.argv) < 2:
        print("用法：python tools/make_print_html.py <html> [<html> ...]")
        return 1
    for src in sys.argv[1:]:
        p = src if os.path.isabs(src) else os.path.join(ROOT, src)
        if not os.path.exists(p):
            print(f"[print] 缺文件：{src}")
            continue
        html = open(p, "r", encoding="utf-8", errors="ignore").read()
        if "</head>" in html:
            html = html.replace("</head>", LIGHT + "</head>", 1)
        else:
            html = LIGHT + html
        name = os.path.splitext(os.path.basename(p))[0]
        out = os.path.join(os.path.dirname(p), f"{name}_print.html")
        open(out, "w", encoding="utf-8").write(html)
        print(f"[print] {os.path.basename(p)} → {os.path.basename(out)}  ({len(html)//1024} KB)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
