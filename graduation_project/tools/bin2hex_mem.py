#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
bin2hex_mem.py —— 把二进制内存镜像转成 $readmemh 能吃的十六进制文本

背景（§162）：
  PS VIP 的 pre_load_mem_from_file 内部是
      $readmemh(file_name, ddr_mem0, addr[27:0], addr[27:0]+(no_of_bytes-1));
  它只能读**十六进制文本**（每行一个 hex 字），直接喂 .bin 会静默失败，
  内存保持 VIP 填充值 0xDEC0DEE3。而 VIP 的 backdoor（write_mem）与 AXI 前台
  不共享存储，所以灌数据只能走这个 API —— 那就必须提供 hex 文本。

用法：
  python tools/bin2hex_mem.py <in.bin> <out.hex> [--width 128] [--endian little]

参数：
  --width   每个 hex 字的位宽，必须等于 VIP 的 data_width（默认 128 = HP0 位宽）
  --endian  little（默认，AXI 小端：文件第 0 字节落在字的最低位）
            big    （文件第 0 字节落在字的最高位）

输出格式：每行一个 hex 值，位宽 = width/4 个字符，无 0x 前缀，无下划线。
"""
import argparse
import os
import sys


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--width", type=int, default=128)
    ap.add_argument("--endian", choices=["little", "big"], default="little")
    args = ap.parse_args()

    if args.width % 8 != 0:
        print(f"ERROR: width={args.width} 必须是 8 的倍数", file=sys.stderr)
        return 1
    nbytes = args.width // 8
    ndigits = args.width // 4

    with open(args.src, "rb") as f:
        data = f.read()
    if len(data) % nbytes != 0:
        print(f"WARN: 文件 {len(data)} B 不是 {nbytes} B 的整数倍，尾部会补 0", file=sys.stderr)
        data += b"\x00" * (nbytes - len(data) % nbytes)

    lines = []
    for off in range(0, len(data), nbytes):
        chunk = data[off:off + nbytes]
        val = int.from_bytes(chunk, byteorder=args.endian, signed=False)
        lines.append(f"{val:0{ndigits}x}")

    with open(args.dst, "w", newline="\n") as f:
        f.write("\n".join(lines))
        f.write("\n")

    print(f"  in : {args.src}  {len(data):,} B")
    print(f"  out: {args.dst}  {len(lines):,} 行 x {args.width} bit  ({os.path.getsize(args.dst):,} B)")
    print(f"  endian={args.endian}  width={args.width}")
    print(f"  首行: {lines[0]}")
    print(f"  末行: {lines[-1]}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
