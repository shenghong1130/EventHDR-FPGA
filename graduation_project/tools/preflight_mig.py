# -*- coding: utf-8 -*-
"""
preflight_mig.py —— PL DDR4 (MIG native UI) 上板前静态体检（不需要 Vivado）

基准：dram_eval/pl_ddr_ui_test（AXU15EG 实板，6 项自检 + 2GB 扫描全 PASS）
      - constr/pl_ddr_ui_test.xdc   ← 引脚与时钟的唯一真值
      - README §6                   ← MIG 参数唯一真值

检查项：
  A) 引脚：我们的 axu15eg_pl_ddr4.xdc 与实板 xdc 逐脚比对（缺/多/错位）
  B) 时钟：sys_clk_p/n 差分 + create_clock 周期 5.000ns
  C) MIG 参数：DataWidth/TimePeriod/InputClockPeriod/AxiSelection/CWL/MemoryPart
  D) BD 挂接：add_mig_pl_ddr.tcl 是否连全 clk_ui / reset_ui_n / ddr_ready / 12 条 app_*

用法： python tools/preflight_mig.py        (返回码 0=PASS, 1=FAIL)
"""
import io
import os
import re
import sys

ROOT = r"d:/1.Project/3DGS/DVS_camera/fpga_preprocess_ip"
OUR_XDC = ROOT + "/fpga/constraints/axu15eg_pl_ddr4.xdc"
REF_XDC = ROOT + "/dram_eval/pl_ddr_ui_test/constr/pl_ddr_ui_test.xdc"
OUR_MIG = ROOT + "/fpga/board/alinx_axu15eg/axu15eg_pl_ddr4_mig.tcl"
OUR_BD = ROOT + "/fpga/add_mig_pl_ddr.tcl"

fails = []
passes = []


def ok(msg):
    passes.append(msg)
    print("[PASS] " + msg)


def bad(msg):
    fails.append(msg)
    print("[FAIL] " + msg)


def read(p):
    with io.open(p, "r", encoding="utf-8", errors="replace") as f:
        return f.read()


def parse_pins(text):
    """返回 {(base,idx): pin}；兼容 get_ports "x[0]" 与 get_ports {x[0]} 两种写法"""
    d = {}
    for m in re.finditer(r'set_property\s+PACKAGE_PIN\s+([A-Za-z0-9_]+)\s*\[\s*get_ports\s+(.+?)\s*\]\s*$',
                         text, re.M):
        pin, raw = m.group(1), m.group(2).strip()
        name = raw.strip().strip('"').strip("{}").strip()
        idxm = re.search(r"\[(\d+)\]$", name)
        base = re.sub(r"\[\d+\]$", "", name)
        key = (base, idxm.group(1) if idxm else "")
        d[key] = pin
    return d


print("=" * 70)
print("A) 引脚比对（基准 = 实板 pl_ddr_ui_test.xdc）")
print("=" * 70)
def ddr_only(d):
    """只比对 DDR4 数据/地址/控制引脚（实板工程另含 LED、以及 sys_clk 走 system.xdc）
    DM 归一化：官方 xdc 用 c0_ddr4_dm_n，MIG 2.2 native 用 c0_ddr4_dm_dbi_n，同脚"""
    out = {}
    for (base, idx), pin in d.items():
        if not base.startswith("c0_ddr4_"):
            continue
        if base == "c0_ddr4_dm_n":
            base = "c0_ddr4_dm_dbi_n"
        out[(base, idx)] = pin
    return out


ours = ddr_only(parse_pins(read(OUR_XDC)))
ref = ddr_only(parse_pins(read(REF_XDC)))
# dm 归一化已在 ddr_only() 内完成；这里直接用基准集合
ref_all = dict(ref)

missing = [k for k in ref_all if k not in ours]
extra = [k for k in ours if k not in ref_all]
mismatch = [k for k in ref_all if k in ours and ours[k] != ref_all[k]]

if not missing and not extra and not mismatch:
    ok("引脚 %d 个，与实板完全一致" % len(ours))
else:
    if missing:
        bad("缺少 %d 个引脚约束，例：%s" % (len(missing), missing[:5]))
    if extra:
        bad("多出 %d 个引脚，例：%s" % (len(extra), extra[:5]))
    if mismatch:
        bad("%d 个引脚号不一致，例：%s" % (len(mismatch), [(k, ours[k], ref_all[k]) for k in mismatch[:5]]))

# dm_dbi_n 命名
txt_our = read(OUR_XDC)
if "c0_ddr4_dm_dbi_n[" in txt_our:
    ok("DM 端口名 = c0_ddr4_dm_dbi_n[k]（MIG 2.2 native 实际名）")
else:
    bad("DM 端口名不是 c0_ddr4_dm_dbi_n[k]（照抄官方会约束不上）")

print()
print("=" * 70)
print("B) 时钟约束")
print("=" * 70)
for pat, desc in [
    (r'sys_clk_p', "sys_clk_p 存在"),
    (r'sys_clk_n', "sys_clk_n 存在"),
    (r'create_clock[^\n]*-period\s+5\.000', "create_clock -period 5.000ns"),
    (r'DIFF_SSTL12', "DIFF_SSTL12 电平标准"),
    (r'INTERNAL_VREF\s+0\.6', "INTERNAL_VREF 0.6 (bank65)"),
]:
    if re.search(pat, txt_our):
        ok(desc)
    else:
        bad("缺少：" + desc)

print()
print("=" * 70)
print("C) MIG 参数（基准 = README §6 / 实板）")
print("=" * 70)
tm = read(OUR_MIG)
for pat, desc in [
    (r'DDR4_DataWidth\s*\}?\s*\{?\s*32', "DataWidth = 32"),
    (r'DDR4_TimePeriod\s*\}?\s*\{?\s*833', "TimePeriod = 833 ps"),
    (r'DDR4_InputClockPeriod\s*\}?\s*\{?\s*4998', "InputClockPeriod = 4998 ps"),
    (r'DDR4_AxiSelection\s*\}?\s*\{?\s*false', "AxiSelection = false (native UI)"),
    (r'DDR4_CasWriteLatency\s*\}?\s*\{?\s*12', "CasWriteLatency = 12"),
    (r'MT40A512M16HA-083E', "MemoryPart = MT40A512M16HA-083E"),
    (r'DDR4_MemoryPart', "MemoryPart 显式设置"),
]:
    if re.search(pat, tm, re.I):
        ok(desc)
    else:
        bad("MIG 参数缺/不符：" + desc)

print()
print("=" * 70)
print("D) BD 挂接齐全性")
print("=" * 70)
tb = read(OUR_BD)
sig = ["app_addr", "app_cmd", "app_en", "app_rdy", "app_wdf_data", "app_wdf_wren",
       "app_wdf_end", "app_wdf_mask", "app_wdf_rdy", "app_rd_data", "app_rd_data_valid",
       "app_rd_data_end", "clk_ui", "reset_ui_n", "ddr_ready"]
lack = [s for s in sig if s not in tb]
if lack:
    bad("add_mig_pl_ddr.tcl 缺信号连接：%s" % lack)
else:
    ok("12 条 app_* + clk_ui/reset_ui_n/ddr_ready 全部连接")
if "validate_bd_design" in tb:
    ok("调用 validate_bd_design")
else:
    bad("未调用 validate_bd_design")

print()
print("=" * 70)
print("RESULT: %s  (PASS=%d FAIL=%d)" % ("PASS" if not fails else "FAIL", len(passes), len(fails)))
print("=" * 70)
sys.exit(0 if not fails else 1)
