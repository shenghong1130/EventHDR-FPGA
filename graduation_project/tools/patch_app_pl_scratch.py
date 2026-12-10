# -*- coding: utf-8 -*-
"""
patch_app_pl_scratch.py —— app 侧支持"scratch 在 PL DDR"(WP5)

三件事：
  1) efhi_regs.h 增加 PL 窗口常量与 CTRL/STATUS 位
       A_SCRA_PL = 0x0800_0000 / A_SCRB_PL = 0x0809_2750（PL-only，PS 不可访问）
       R_CTRL_SCRATCH_PL_EN = bit4 / R_ST_DDR_READY = bit7
  2) main.c 增加编译开关 EFHI_SCRATCH_IN_PL（默认 0，基线行为完全不变）
       为 1 时：等 DDR_READY → 用 PL 基址 → CTRL 置 bit4
  3) 为 1 时**跳过** PS 侧对 scratch 的 invalidate 与逐字节比对
       （MIG 不挂 PS，PS 读 0x0800_0000 会 data abort，必须跳过）

用法: python tools/patch_app_pl_scratch.py
"""
import io
import sys

ROOT = r"d:/1.Project/3DGS/DVS_camera/fpga_preprocess_ip/fpga/vitis/efhi_test/src"
H = ROOT + "/efhi_regs.h"
C = ROOT + "/main.c"


def edit(path, fn):
    with io.open(path, "r", encoding="utf-8") as f:
        s = f.read()
    s2, n = fn(s)
    if n:
        with io.open(path, "w", encoding="utf-8", newline="") as f:
            f.write(s2)
    print("%-14s changed=%d" % (path.split("/")[-1], n))
    return n


MARK_H = "/* ---- WP5：PL 侧 DDR4 窗口（仅 PL 主口可见，PS 不可访问）---- */"


def fix_header(s):
    n = 0
    if MARK_H in s:
        return s, 0
    anchor = "#define SZ_SCRATCH  9600000u"
    add = (anchor + "\n\n" + MARK_H + "\n"
           "#define A_SCRA_PL   0x08000000u   /* scratch A（PL DDR，MIG native UI 窗口起点） */\n"
           "#define A_SCRB_PL   0x08092750u   /* scratch B = A + SZ_SCRATCH(9,600,000) */\n"
           "#define R_CTRL_SCRATCH_PL_EN (1u << 4)  /* CTRL bit4：1=scratch 在 PL DDR（需 DDR_READY） */\n"
           "#define R_ST_DDR_READY       (1u << 7)  /* STATUS bit7：MIG init_calib_complete 已同步 */")
    if anchor in s:
        s = s.replace(anchor, add, 1)
        n += 1
    # 更新 STATUS 注释
    old_c = "bit6 CLEAR_DONE */"
    if old_c in s:
        s = s.replace(old_c, "bit6 CLEAR_DONE bit7 DDR_READY */", 1)
        n += 1
    return s, n


MARK_C = "/* ---- WP5：scratch 位置开关（0=PS DDR，基线行为不变；1=PL DDR，MIG native UI）---- */"


def fix_main(s):
    n = 0
    # 1) 文件顶部开关（放在第一个 #include 之前）
    if MARK_C not in s:
        i = s.find("#include")
        if i > 0:
            blk = (MARK_C + "\n"
                   "#ifndef EFHI_SCRATCH_IN_PL\n"
                   "#define EFHI_SCRATCH_IN_PL 0\n"
                   "#endif\n\n")
            s = s[:i] + blk + s[i:]
            n += 1

    # 2) 地址下发处：按模式选基址，并在 PL 模式下先等 DDR_READY
    old = "WR(R_SCRATCH_A_LO, A_SCRA);     WR(R_SCRATCH_A_HI, 0);\n"
    if old in s and "SCR_A" not in s:
        new = (
            "#if EFHI_SCRATCH_IN_PL\n"
            "    /* ★等 MIG 校准完成再下发地址：POR + DDR4 校准可能 > 0.2 s，不能提前判死 */\n"
            "    {\n"
            "        unsigned long guard = 0;\n"
            "        while ((RD(R_STATUS) & R_ST_DDR_READY) == 0u) {\n"
            "            if (++guard > 200000000ul) { xil_printf(\"[ddr] ERROR: DDR_READY timeout\\r\\n\"); break; }\n"
            "        }\n"
            "        xil_printf(\"[ddr] DDR_READY=%u\\r\\n\", (unsigned)((RD(R_STATUS) >> 7) & 1u));\n"
            "    }\n"
            "    const unsigned SCR_A = A_SCRA_PL, SCR_B = A_SCRB_PL;\n"
            "#else\n"
            "    const unsigned SCR_A = A_SCRA,    SCR_B = A_SCRB;\n"
            "#endif\n"
            "    WR(R_SCRATCH_A_LO, SCR_A);      WR(R_SCRATCH_A_HI, 0);\n")
        s = s.replace(old, new, 1)
        n += 1
    old_b = "WR(R_SCRATCH_B_LO, A_SCRB);     WR(R_SCRATCH_B_HI, 0);\n"
    if old_b in s:
        s = s.replace(old_b, "    WR(R_SCRATCH_B_LO, SCR_B);      WR(R_SCRATCH_B_HI, 0);\n", 1)
        n += 1

    # 3) CTRL 写入处加 bit4
    old_ctrl = "WR(R_CTRL, (1u << 2) | (1u << 0));        /* IRQ_EN | START */"
    if old_ctrl in s:
        new_ctrl = ("#if EFHI_SCRATCH_IN_PL\n"
                    "    WR(R_CTRL, (1u << 2) | (1u << 0) | R_CTRL_SCRATCH_PL_EN);  /* IRQ_EN|START|scratch_pl_en */\n"
                    "#else\n"
                    "    WR(R_CTRL, (1u << 2) | (1u << 0));        /* IRQ_EN | START */\n"
                    "#endif")
        s = s.replace(old_ctrl, new_ctrl, 1)
        n += 1

    # 4) PS 侧 invalidate / 比对：PL 模式下 scratch 对 PS 不可见，必须跳过
    old_inv = ("    Xil_DCacheInvalidateRange(A_SCRA,   SZ_SCRATCH);\n"
               "    Xil_DCacheInvalidateRange(A_SCRB,   SZ_SCRATCH);\n")
    if old_inv in s:
        new_inv = ("#if !EFHI_SCRATCH_IN_PL\n"
                   "    /* scratch 在 PL DDR 时 PS 不可访问（MIG 不挂 PS）⇒ 必须跳过，否则 data abort */\n"
                   "    Xil_DCacheInvalidateRange(A_SCRA,   SZ_SCRATCH);\n"
                   "    Xil_DCacheInvalidateRange(A_SCRB,   SZ_SCRATCH);\n"
                   "#endif\n")
        s = s.replace(old_inv, new_inv, 1)
        n += 1

    for tag in ("vox_a_diff", "vox_b_diff"):
        key = "res->%s = diff_bytes(" % tag
        i = s.find(key)
        if i >= 0 and ("#if !EFHI_SCRATCH_IN_PL\n    " + key) not in s:
            j = s.find("\n", i) + 1
            line = s[i:j]
            s = s[:i] + "#if !EFHI_SCRATCH_IN_PL   /* PL 模式下 PS 读不到 scratch，跳过该比对 */\n    " + line + "#endif\n" + s[j:]
            n += 1

    return s, n


t = 0
t += edit(H, fix_header)
t += edit(C, fix_main)
print("TOTAL changed =", t)
sys.exit(0 if t > 0 else 2)
