#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
trim_png.py —— 裁掉 PNG 四周纯色（默认近似白/近似黑）边，减小嵌入尺寸。

用法：python tools/trim_png.py <输入.png> [输出.png] [--bg 255|0]
"""
import sys
from PIL import Image, ImageChops


def main():
    if len(sys.argv) < 2:
        print("用法：python tools/trim_png.py <输入.png> [输出.png] [--bg 255|0]")
        return 1
    src = sys.argv[1]
    dst = sys.argv[2] if len(sys.argv) > 2 and not sys.argv[2].startswith("--") else src
    bg = 255
    if "--bg" in sys.argv:
        bg = int(sys.argv[sys.argv.index("--bg") + 1])

    im = Image.open(src).convert("RGB")
    w, h = im.size
    # 用四角像素估计背景色
    corners = [im.getpixel((0, 0)), im.getpixel((w - 1, 0)),
               im.getpixel((0, h - 1)), im.getpixel((w - 1, h - 1))]
    bgcol = max(set(corners), key=corners.count)
    bgim = Image.new("RGB", im.size, bgcol)
    diff = ImageChops.difference(im, bgim).convert("L").point(lambda p: 255 if p > 12 else 0)
    box = diff.getbbox()
    if box:
        pad = 8
        box = (max(0, box[0] - pad), max(0, box[1] - pad),
               min(w, box[2] + pad), min(h, box[3] + pad))
        im = im.crop(box)
    im.save(dst)
    print(f"[trim] {src} {w}x{h} → {im.size[0]}x{im.size[1]}  bg={bgcol}  → {dst}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
