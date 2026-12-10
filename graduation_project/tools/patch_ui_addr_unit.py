# -*- coding: utf-8 -*-
"""
patch_ui_addr_unit.py —— 修正 MIG native UI 的两个"仿真发现不了、上板必炸"的点

依据：dram_eval/pl_ddr_ui_test（AXU15EG 实板已验证）README §8.2 与 §6
  1) MIG 的 app_addr 单位 = DDR 位宽字节数（32bit ⇒ 4B），不是 UI 字(32B)
       正确换算：app_addr = byte_addr >> 2   （等价 ui_word_index << 3）
     我们的引擎原来用 byte>>5（按 UI 字），会导致 7/8 的字读回错误
     同时把行为模型 ui_slv_ddr 的索引反过来（app_addr >> 3 → 字索引），
     让"仿真语义 == 硬件语义"，否则仿真永远发现不了这个错
  2) MIG 2.2 native 的 DM 端口名是 c0_ddr4_dm_dbi_n[k]（官方 xdc 写 dm_n[k]）

用法： python tools/patch_ui_addr_unit.py
幂等：重复运行不会二次修改
"""
import io
import re
import sys

ROOT = r"d:/1.Project/3DGS/DVS_camera/fpga_preprocess_ip"


def rw(path, fn):
    p = ROOT + "/" + path
    with io.open(p, "r", encoding="utf-8") as f:
        s = f.read()
    s2, n = fn(s)
    if n:
        with io.open(p, "w", encoding="utf-8", newline="") as f:
            f.write(s2)
    print("%-42s changed=%d" % (path, n))
    return n


# ------------------------------------------------------------------ 1) 引擎
def fix_engine(s):
    n = 0
    # 1a 新增 SA 常量
    if "localparam int SA" not in s:
        old = "localparam int SB = $clog2(BEAT_B);"
        new = (old + "\n  // ★app_addr 单位 = DDR 位宽字节数(32bit DDR4 ⇒ 4B)，不是 UI 字：见实板工程 README §8.2\n"
               "  localparam int SA = SB - 3;               // 字节地址 → app_addr：byte>>2")
        if old in s:
            s = s.replace(old, new, 1)
            n += 1
    # 1b 换算改用 SA
    old = "assign app_addr     = w_cmd_ph ? UI_AW'(w_addr >> SB) : UI_AW'(r_addr >> SB);"
    new = "assign app_addr     = w_cmd_ph ? UI_AW'(w_addr >> SA) : UI_AW'(r_addr >> SA);"
    if old in s:
        s = s.replace(old, new, 1)
        n += 1
    # 1c 头注释纠正
    old_c = "//     · app_addr 单位 = UI 字（32 B）⇒ app_addr = byte_addr >> 5"
    new_c = "//     · app_addr 单位 = DDR 位宽字节数（32bit ⇒ 4 B）⇒ app_addr = byte_addr >> 2（实板核实）"
    if old_c in s:
        s = s.replace(old_c, new_c, 1)
        n += 1
    return s, n


# ------------------------------------------------------------------ 2) 行为模型
def fix_model(s):
    n = 0
    if "addr_word" not in s:
        # 2a 声明：紧跟 BL localparam
        old = "localparam int BL      = 1;"
        new = (old + "\n  // ★app_addr 单位是 4B（DDR 32bit），本模型按 UI 字(32B)存储 ⇒ 先还原成字索引\n"
               "  wire [ADDR_W-1:0] addr_word = app_addr >> 3;")
        if old in s:
            s = s.replace(old, new, 1)
            n += 1
        # 2b 写路径直接落盘
        c = s.count("mem[int'(app_addr)]")
        if c:
            s = s.replace("mem[int'(app_addr)]", "mem[int'(addr_word)]")
            n += c
    # 2c 读命令登记
    if "rd_addr <= app_addr;" in s:
        s = s.replace("rd_addr <= app_addr;", "rd_addr <= addr_word;")
        n += 1
    # 2d 越界判据
    if "(int'(app_addr) + BL) > WORDS" in s:
        s = s.replace("(int'(app_addr) + BL) > WORDS", "(int'(addr_word) + BL) > WORDS")
        n += 1
    # 2e 写地址保持
    if "wr_addr_hold <= app_addr;" in s:
        s = s.replace("wr_addr_hold <= app_addr;", "wr_addr_hold <= addr_word;")
        n += 1
    # 2f 头注释
    old_c = "//     · app_addr 以 **UI 字**为单位"
    new_c = "//     · app_addr 以 **4B(DDR 位宽字节数)** 为单位（实板核实），模型内部换算成 UI 字索引"
    if old_c in s:
        s = s.replace(old_c, new_c, 1)
        n += 1
    return s, n


# ------------------------------------------------------------------ 3) 约束
def fix_xdc(s):
    c = s.count("c0_ddr4_dm_n[")
    if c:
        s = s.replace("c0_ddr4_dm_n[", "c0_ddr4_dm_dbi_n[")
    return s, c


total = 0
total += rw("rtl/rtl/mig_ui_master.sv", fix_engine)
total += rw("rtl/tb/ui_slv_ddr.sv", fix_model)
total += rw("fpga/constraints/axu15eg_pl_ddr4.xdc", fix_xdc)
print("TOTAL changed =", total)
sys.exit(0 if total > 0 else 2)
