# -*- coding: utf-8 -*-
"""
patch_app_scratch_pl_mode_a.py —— 把"PL 模式下无 int32 体素交付"落成正式口径（方案 A）

决策（用户 2026-10-27）：scratch 迁 PL DDR 后 **不搬 int32 体素**。
  - PL DDR 本身已由 dram_eval/pl_ddr_ui_test 在实板验证（6 项自检 + 2GB 扫描全 PASS）
  - 数据正确性的下游核对属于"外部"职责；板内只保留 int8/ldr/计数/ABSMAX 判据

改动：
  1) efhi_regs.h：把 EFHI_SCRATCH_IN_PL 开关移到这里（两个 .c 都能看到）
  2) main.c    ：删除本地开关定义（避免重复定义），并把 SKIPPED 打印改成正式口径
  3) efhi_net.c：ch2/ch3（回读 scratch）在 PL 模式下返回 0（调用方已有 base==0 拒绝）

用法： python tools/patch_app_scratch_pl_mode_a.py
"""
import io
import sys

SRC = r"d:/1.Project/3DGS/DVS_camera/fpga_preprocess_ip/fpga/vitis/efhi_test/src"
H = SRC + "/efhi_regs.h"
C = SRC + "/main.c"
N = SRC + "/efhi_net.c"


def edit(path, fn):
    with io.open(path, "r", encoding="utf-8") as f:
        s = f.read()
    s2, n = fn(s)
    if n:
        with io.open(path, "w", encoding="utf-8", newline="") as f:
            f.write(s2)
    print("%-14s changed=%d" % (path.split("/")[-1], n))
    return n


MARK = "/* ---- WP5：scratch 位置开关（0=PS DDR 基线；1=PL DDR/MIG native）---- */"


def fix_header(s):
    n = 0
    if "EFHI_SCRATCH_IN_PL" in s:
        return s, 0
    anchor = "#define R_ST_DDR_READY       (1u << 7)"
    add = (anchor + "\n\n" + MARK + "\n"
           "/* 1 = scratch 在 PL DDR：SC/SCAN/CLEAR 走 native UI，PS 不可访问该窗口。\n"
           "   此时 voxel(int32) 不再交付给 PS（方案 A，2026-10-27 决策）：\n"
           "   PS 侧只判 event_int8 + ldr_u8 逐字节、ACC/ABSMAX/丢弃计数、ERROR_CODE；\n"
           "   PL DDR 通路的正确性由 dram_eval/pl_ddr_ui_test 的 6 项自检保证。 */\n"
           "#ifndef EFHI_SCRATCH_IN_PL\n"
           "#define EFHI_SCRATCH_IN_PL 0\n"
           "#endif")
    if anchor in s:
        s = s.replace(anchor, add, 1)
        n += 1
    return s, n


def fix_main(s):
    n = 0
    old = ("/* ---- WP5：scratch 位置开关（0=PS DDR，基线行为不变；1=PL DDR，MIG native UI）---- */\n"
           "#ifndef EFHI_SCRATCH_IN_PL\n"
           "#define EFHI_SCRATCH_IN_PL 0\n"
           "#endif\n\n")
    if old in s:
        s = s.replace(old, "/* WP5：scratch 位置开关定义已移到 efhi_regs.h（efhi_net.c 也要用） */\n\n", 1)
        n += 1
    for who in ("A", "B"):
        o = '[cmp] voxel(%s) SKIPPED (scratch in PL DDR, PS 不可读)' % who
        if o in s:
            s = s.replace(o, '[cmp] voxel(%s) N/A (PL 模式：int32 不交付 PS，方案 A)' % who, 1)
            n += 1
    return s, n


def fix_net(s):
    n = 0
    old = """    case 2: return A_SCRA;
    case 3: return A_SCRB;"""
    new = """#if EFHI_SCRATCH_IN_PL
    /* 方案 A：scratch 在 PL DDR，PS 读该窗口会 data abort ⇒ 返回 0（调用方 base==0 即丢弃请求） */
    case 2: return 0u;
    case 3: return 0u;
#else
    case 2: return A_SCRA;
    case 3: return A_SCRB;
#endif"""
    if old in s and "EFHI_SCRATCH_IN_PL" not in s:
        s = s.replace(old, new, 1)
        n += 1
    return s, n


t = 0
t += edit(H, fix_header)
t += edit(C, fix_main)
t += edit(N, fix_net)
print("TOTAL changed =", t)
sys.exit(0 if t > 0 else 2)
