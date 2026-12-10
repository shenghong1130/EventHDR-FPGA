#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
extract_svg_page.py —— 从交互式 HTML（如 archify 页面）里抽出内联 <svg>，
再包成一个"静态、无 UI"的 HTML，交给 Word 转 PDF/PNG。

用法：python tools/extract_svg_page.py <输入.html> <输出名>
输出：artifacts/_fig_<输出名>.svg  +  artifacts/_fig_<输出名>_static.html
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ART = os.path.join(ROOT, "artifacts")


def main():
    if len(sys.argv) < 3:
        print("用法：python tools/extract_svg_page.py <输入.html> <输出名>")
        return 1
    src = sys.argv[1]
    name = sys.argv[2]
    html = open(src, "r", encoding="utf-8", errors="ignore").read()

    # 1) 收集页面所有 <style> 内容（SVG 可能依赖页面 CSS 类）
    styles = re.findall(r"<style[^>]*>(.*?)</style>", html, re.S | re.I)
    css = "\n".join(styles)

    # 2) 找出所有 <svg>...</svg>，取"最大"的那一个（主图）
    svgs = re.findall(r"<svg\b.*?</svg>", html, re.S | re.I)
    if not svgs:
        print("[extract] 没找到内联 <svg> ✗")
        return 1
    svg = max(svgs, key=len)
    print(f"[extract] <svg> 共 {len(svgs)} 个，取最大：{len(svg)} 字节")

    svg_path = os.path.join(ART, f"_fig_{name}.svg")
    open(svg_path, "w", encoding="utf-8").write(svg)

    # 3) 包成静态页（白底、居中、尽量原尺寸）
    page = f"""<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>{name}</title>
<style>
  body {{ margin: 0; padding: 12px; background: #ffffff; }}
  .wrap {{ display: inline-block; }}
  svg {{ max-width: 100%; height: auto; }}
  {css}
</style></head>
<body><div class="wrap">{svg}</div></body></html>
"""
    html_path = os.path.join(ART, f"_fig_{name}_static.html")
    open(html_path, "w", encoding="utf-8").write(page)
    print(f"[extract] 输出：{os.path.basename(svg_path)}  +  {os.path.basename(html_path)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
