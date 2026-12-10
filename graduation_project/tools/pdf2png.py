#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
pdf2png.py —— 把 artifacts/_fig_*.pdf 逐页转 PNG（供设计文档嵌入）

用法：python tools/pdf2png.py [dpi]
输出：artifacts/_fig_<name>_p<页号>.png
"""
import os
import sys
import glob

import fitz  # PyMuPDF

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ART = os.path.join(ROOT, "artifacts")
DPI = int(sys.argv[1]) if len(sys.argv) > 1 else 150


def main():
    pdfs = sorted(glob.glob(os.path.join(ART, "_fig_*.pdf")))
    if not pdfs:
        print("[pdf2png] 没找到 artifacts/_fig_*.pdf")
        return 1
    for pdf in pdfs:
        name = os.path.basename(pdf)[len("_fig_"):-len(".pdf")]
        doc = fitz.open(pdf)
        outs = []
        for i, page in enumerate(doc):
            pix = page.get_pixmap(dpi=DPI)
            out = os.path.join(ART, f"_fig_{name}_p{i+1}.png")
            pix.save(out)
            outs.append((out, pix.width, pix.height, os.path.getsize(out)))
        print(f"[pdf2png] {name}: {len(doc)} 页 @ {DPI} dpi")
        for out, w, h, sz in outs:
            print(f"    {os.path.basename(out):<34} {w}x{h}  {sz//1024} KB")
        doc.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
