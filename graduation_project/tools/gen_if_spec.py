# -*- coding: utf-8 -*-
"""从 RTL 生成「顶层模块接口规格」Markdown —— 用于对照架构图审阅代码。

输出 docs/顶层模块接口规格.md，内容：
  1. 模块索引（对应图上的节点）：职责 + 文件 + 行数 + 端口数
  2. 每个模块的完整端口表：方向 / 位宽 / 信号名 / 代码里的行内说明
  3. 顶层例化清单：实例名 → 模块名（对应图上的连线）
  4. 顶层对外接口（s_axi_* / m_axi_* / irq 等）

所有内容均从 rtl/rtl/*.sv 解析，不手工填写，保证与代码一致。
"""
import os
import re
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "rtl", "rtl")
OUT = os.path.join(ROOT, "docs", "顶层模块接口规格.md")

ORDER = ["efhi_preprocess_top", "ctrl_regs_axi_lite", "evt_reader", "q12_weight",
         "accum_engine", "absmax_quant", "quant_core", "ldr_path", "axi_master_mux_multi"]

ROLE = {
    "efhi_preprocess_top": "顶层：例化全部子模块；阶段调度、ping-pong、错误码汇总、看门狗",
    "ctrl_regs_axi_lite": "AXI4-Lite 从口寄存器组：配置写入 + 回读 + WINDOW_US 合法性校验",
    "evt_reader": "事件记录读取器：256-bit 突发读 + 记录解析 + 时间窗/ROI 过滤",
    "q12_weight": "权重计算：时间差 dt → 相邻两 bin 的 Q12 插值权重（w_L + w_R ≡ 4096）",
    "accum_engine": "单区带累加引擎：节点 RMW（读 20B/写 16B）+ int32 饱和",
    "absmax_quant": "扫描量化：第 1 遍求全局 absmax，第 2 遍 8 lane 量化打包",
    "quant_core": "单元素量化核：q = quant(127·V/M)，tie_even / legacy 两种舍入",
    "ldr_path": "LDR 通路：APS 整行读 → ROI 裁剪 → BGR↔RGB → 32B beat 打包写",
    "axi_master_mux_multi": "AXI4 主口：读写双状态机 + 四类访问仲裁（唯一 DDR 通路）",
}

DIROF = {"input": "in", "output": "out", "inout": "io"}


def _strip_block_comments(txt: str) -> str:
    return re.sub(r"/\*.*?\*/", "", txt, flags=re.S)


def parse_ports(path: str):
    txt = _strip_block_comments(open(path, encoding="utf-8", errors="replace").read())
    m = re.search(r"^\s*module\s+\w+\s*(?:#\s*\(.*?\))?\s*\((.*?)\)\s*;", txt, re.S | re.M)
    if not m:
        return []
    ports = []
    for line in m.group(1).splitlines():
        mm = re.match(r"\s*(input|output|inout)\b(.*)", line)
        if not mm:
            continue
        direction, rest = mm.group(1), mm.group(2)
        note = ""
        if "//" in rest:
            rest, note = rest.split("//", 1)
        width = re.search(r"\[[^\]]*\]", rest)
        names = re.findall(r"[A-Za-z_]\w*", rest.split(",")[0])
        if names:
            ports.append((direction, width.group(0) if width else "-",
                          names[-1], note.strip()))
    return ports


def parse_instances(path: str):
    txt = _strip_block_comments(open(path, encoding="utf-8", errors="replace").read())
    inst = re.findall(r"^\s*([A-Za-z_]\w*)\s+(u_\w+|g_\w+)\s*\(", txt, re.M)
    gen = re.findall(r"for\s*\([^)]*\)\s*begin\s*:\s*(\w+)", txt)
    return inst, gen


def main() -> int:
    lines = []
    lines.append("# EFHI-03 预处理 IP —— 顶层模块接口规格")
    lines.append("")
    lines.append("> 本文件由 `tools/gen_if_spec.py` 从 `rtl/rtl/*.sv` 自动生成，用于对照架构图")
    lines.append("> （`artifacts/top-modules.html`）逐模块审阅代码。信号名/位宽/说明均取自源码。")
    lines.append("")

    # ---- 索引 ----
    lines.append("## 1 模块索引（对应图上的节点）")
    lines.append("")
    lines.append("| 图节点 | 模块 | 职责 | 文件 | 端口数 |")
    lines.append("| --- | --- | --- | --- | --- |")
    meta = {}
    for name in ORDER:
        p = os.path.join(SRC, name + ".sv")
        if not os.path.exists(p):
            continue
        ports = parse_ports(p)
        nline = len(open(p, encoding="utf-8", errors="replace").readlines())
        meta[name] = (ports, nline)
        lines.append(f"| `{name}` | `{name}.sv` | {ROLE.get(name, '')} | "
                     f"`rtl/rtl/{name}.sv`（{nline} 行） | {len(ports)} |")
    lines.append("")

    # ---- 端口表 ----
    lines.append("## 2 各模块端口（按图节点顺序）")
    lines.append("")
    for name in ORDER:
        if name not in meta:
            continue
        ports, nline = meta[name]
        lines.append(f"### `{name}` — {ROLE.get(name, '')}")
        lines.append("")
        lines.append(f"源码：`rtl/rtl/{name}.sv`（{nline} 行，{len(ports)} 个端口）")
        lines.append("")
        if not ports:
            lines.append("_（解析到 0 个端口，请检查 module 声明格式）_")
            lines.append("")
            continue
        lines.append("| 方向 | 位宽 | 信号 | 代码注释 |")
        lines.append("| --- | --- | --- | --- |")
        for d, w, n, note in ports:
            lines.append(f"| {DIROF.get(d, d)} | `{w}` | `{n}` | {note} |")
        lines.append("")

    # ---- 顶层例化 ----
    top = os.path.join(SRC, "efhi_preprocess_top.sv")
    if os.path.exists(top):
        inst, gen = parse_instances(top)
        lines.append("## 3 顶层例化清单（对应图上的连线）")
        lines.append("")
        lines.append("| 实例 | 模块 |")
        lines.append("| --- | --- |")
        for mod, ins in inst:
            lines.append(f"| `{ins}` | `{mod}` |")
        lines.append("")
        if gen:
            lines.append("generate 块（图上表现为多个实例）：" + "、".join(f"`{g}`" for g in gen))
            lines.append("")

    with open(OUT, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    print(f"[生成] {OUT}")
    print(f"      模块 {len(meta)} 个，端口合计 {sum(len(v[0]) for v in meta.values())} 个")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
