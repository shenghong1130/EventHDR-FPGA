# -*- coding: utf-8 -*-
"""生成「接口组视图」HTML —— 每个模块的接口信号组、与对端模块的关系。

分组原则（重新梳理后）：按「交互类别」归并，跨模块命名统一，不按信号方向拆列。
  · 总线类：s_axi_* / m_axi_* / SC-RMW / 读请求 / 写请求
  · 数据流：事件数据流 / 权重数据流 / 量化数据
  · 配置类：时间窗 / 几何与模式 / 地址与模式 / 运行参数（均来自 ctrl_regs，只读消费）
  · 控制类：启动与中止 / 忙碌与完成
  · 状态类：统计与诊断 / 饱和裁剪 / 结果与进度（汇入 ERROR_CODE，PS 回读）
  · 全局：时钟复位

信号名从 rtl/rtl/*.sv 解析；关系描述见 GROUPS（通用）与 REL_OVERRIDE（按模块特化）。
输出：artifacts/if-groups.html
"""
import html
import os
import re
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "rtl", "rtl")
OUT = os.path.join(ROOT, "artifacts", "if-groups.html")

# (正则, 组名, 与对端的通用关系, 对端模块) —— 顺序即优先级
GROUPS = [
    # ---- 总线接口 ----
    (r"^s_axi_", "AXI4-Lite 从口", "PS 为主、本模块为从：寄存器写入即生效且可回读", "PS / 驱动"),
    (r"^m_axi_", "AXI4 主口", "本模块是唯一 AXI 主，DDR 为从：AR/R + AW/W/B", "DDR"),
    (r"^(sc_|rmw_)", "SC / RMW 通道", "引擎请求 → mux 授权 → 读改写真回 → done；同址串行保序", "accum_engine ↔ mux"),
    (r"^rd_", "DDR 读请求", "本模块发起读（地址+长度）→ mux 转 AXI；返回数据本模块消费", "axi_master_mux"),
    (r"^wr_", "DDR 写请求", "本模块发起写（地址+数据+STRB）→ mux 转 AXI；等待 B 完成", "axi_master_mux"),
    # ---- 模块间数据流 ----
    (r"^(ev_valid|ev_ready|ev_x|ev_y|ev_p|ev_bin)", "事件数据流", "evt_reader 生产记录（valid/ready 握手）→ q12_weight 消费", "evt_reader → q12_weight"),
    (r"^(bin_l|w_l|w_r|lane_valid)", "权重数据流", "q12_weight 生产 bin_L/bin_L+1 与 Q12 权重 → 引擎消费做累加", "q12_weight → accum_engine"),
    (r"^ev_w_|^ev_inc|^ev_acc|^ev_sat", "权重增量接口", "引擎接收极性 + 权重，合成有符号增量后 RMW", "q12_weight → accum_engine"),
    (r"^(v|m|q|recip|legacy)$", "量化数据接口", "体素值 V / 全局 absmax M / 倒数 K / 量化结果 q", "absmax_quant 内部"),
    (r"^(dt_us|t_us|k_q|k_shift|use_exact)", "窗口参数输入", "ctrl_regs 产出的 T/dt 系数与模式位，本模块只读消费", "ctrl_regs"),
    (r"^ev_rd_", "DDR 读请求", "evt_reader 转发给 mux 的事件段读请求与返回 beat 数据", "axi_master_mux"),
    (r"^ev_t$", "事件数据流", "记录时间戳（窗口比较与单调性防呆用）", "evt_reader 内部"),
    (r"^(irq|irq_en|cfg_err|start_pulse|ldr_out_addr|window_id|completed_window|abort|soft_reset|status|PAIR_READY|pair_ready)", "状态与上报", "中断与状态标志 → PS 回读；错误经 ERROR_CODE 汇总", "PS / top"),
    # ---- 配置（均来自 ctrl_regs，只读） ----
    (r"^(window_)", "时间窗配置", "t0（=t_end−T 由 IP 自算）/ T", "ctrl_regs"),
    (r"^(roi_|out_w|out_h|input_bgr)", "几何与模式配置", "ROI 原点、输出尺寸、BGR/RGB 通道序（只读）", "ctrl_regs"),
    (r"^(scratch_|out_addr|aps_|elem_count|legacy_round|event_out_addr)", "地址与模式配置", "scratch/APS/输出基址与舍入模式（只读）", "ctrl_regs"),
    (r"^(evt_addr|rec_count|watchdog_cycles|num_engines|flags|enable|ldr_enable)", "运行参数输入", "全帧记录数、全帧事件基址、阈值、使能（只读）；FLAGS：bit1 LDR_ENABLE · bit2 RESIZE3X3（v2）· bit3 LEGACY_ROUND · bit5 INPUT_BGR", "ctrl_regs"),
    # ---- 控制握手 ----
    (r"^(start|abort_pulse|soft_reset_pulse)$", "启动与中止", "top / PS 发起：启动、立即中止、软复位脉冲", "top / PS"),
    (r"^(busy|done|idle)$", "忙碌与完成", "本模块回给 top 的运行状态（忙/完成/空闲）", "top"),
    # ---- 状态上报 ----
    (r"^(accepted|dropped|drop_roi|order_err|beat_err|wd_|bus_ovf|acc_counted|outstanding_cnt|axi_err_code|mism)", "统计与诊断", "计数/乱序/协议错误/在途/溢出 → 汇总进 ERROR_CODE，PS 回读", "top → PS 回读"),
    (r"^(sat_|clip_seen|clip_flag|clip_lane)", "饱和与裁剪标志", "累加饱和或量化裁剪 → 汇入 ERROR_CODE=2", "top"),
    (r"^(absmax|out_bytes|row_idx)", "结果与进度上报", "ABSMAX 对账值、输出字节数、当前行号", "top → PS 回读"),
    # ---- 全局 ----
    (r"^st_", "统计与诊断", "各子模块统计值 → ctrl_regs 汇总 → PS 回读", "子模块 → ctrl_regs"),
    (r"^scan_rd_", "DDR 读请求", "扫描读请求（mux 侧转发）：第 1/2 遍扫 scratch 的读事务", "absmax_quant ↔ mux"),
    (r"^valid$", "有效握手", "数据有效握手（与 busy/done 同类）", "上游 / 下游"),
    (r"^(clk|reset)", "时钟复位", "全局 clk / 低有效 reset_n", "全局"),
]

# 按（模块, 组名）特化：同一组名在不同模块里语义不同时覆盖
REL_OVERRIDE = {
    ("ctrl_regs_axi_lite", "状态与上报"): "中断输出 / 中断使能 / 配置错误标志 / 启动脉冲 / 窗口号与输出基址 → 供 PS 回读",
    ("efhi_preprocess_top", "状态与上报"): "顶层只对外输出一根中断线 irq（具体错误码请 PS 回读 ERROR_CODE / STATUS 寄存器）",
    ("evt_reader", "DDR 读请求"): "本模块为读发起方：v2 由 IP 自行定位窗（宏 EVT_SEEK：两段二分 + 精确突发；默认整帧顺流）⇒ 段读 EVT_ADDR 起若干条；返回数据入本地缓存，窗外由时间过滤丢弃",
    ("absmax_quant", "DDR 读请求"): "两遍扫描的读发起方：第 1 遍读 scratch 求全局 absmax，第 2 遍重读做量化（4-beat 突发组）",
    ("absmax_quant", "DDR 写请求"): "int8 输出的写发起方：8 lane 量化结果打包成 32B beat 写 EVENT_OUT（2.4 MB）",
    ("ldr_path", "DDR 读请求"): "APS 4K 整行读发起方：整行 aps_stride = 11520 B = 360 beat（mux 按 4 KB 规则自动拆 2 段）；片内先做 3×3 面积平均（FLAGS[2] RESIZE3X3），输出只取 ROI 列区间 2400 px",
    ("ldr_path", "DDR 写请求"): "uint8 输出的写发起方：2400 B/行 = 75 beat（仅 ROI 800×600），行地址 32B 对齐，WSTRB 全 1",
    ("accum_engine", "SC / RMW 通道"): "引擎为请求方：发节点地址 → mux 授权并返回现值 → 饱和加后写回 → done；sc_busy 期间同址串行保序",
    ("evt_reader", "事件数据流"): "本模块为生产方：过滤后的记录流经 valid/ready 交给 q12_weight",
    ("absmax_quant", "结果与进度上报"): "扫出的全局 absmax（PS 可对账）与写出字节数上报给 top",
    ("ldr_path", "结果与进度上报"): "当前处理的 APS 行号上报给 top（进度监控）",
    ("efhi_preprocess_top", "统计与诊断"): "汇总各子模块计数/错误码，经 STATUS/ERROR_CODE 供 PS 回读",
}

ROLE = {
    "efhi_preprocess_top": ("顶层", "例化全部子模块；阶段调度、ping-pong、错误码汇总、看门狗", None),
    "ctrl_regs_axi_lite": ("配置", "AXI4-Lite 寄存器组：写入 + 回读 + WINDOW_US 合法性校验", "PS"),
    "evt_reader": ("事件", "256-bit 突发读 + 记录解析 + 时间窗/ROI 过滤", "mux → 输出给 weight"),
    "q12_weight": ("事件", "dt → 相邻两 bin 的 Q12 权重（w_L + w_R ≡ 4096）", "reader → 输出给引擎"),
    "accum_engine": ("事件", "单区带引擎：节点 RMW + int32 饱和累加", "weight + mux"),
    "absmax_quant": ("输出", "第 1 遍求全局 absmax；第 2 遍 8 lane 量化打包", "mux（读 scratch / 写 int8）"),
    "quant_core": ("输出", "单元素量化核：q = quant(127·V/M)", "absmax_quant 内部"),
    "ldr_path": ("输出", "APS 4K 整行读 → 3×3 面积平均 resize（FLAGS[2]）→ ROI 裁剪 → BGR↔RGB → beat 打包", "mux（读 APS / 写 uint8）"),
    "axi_master_mux_multi": ("总线", "读写双状态机 + 四类访问仲裁（SC > 事件 > 扫描 > APS/输出）", "DDR"),
}

ORDER = ["efhi_preprocess_top", "ctrl_regs_axi_lite", "evt_reader", "q12_weight",
         "accum_engine", "absmax_quant", "quant_core", "ldr_path", "axi_master_mux_multi"]


def parse_ports(path):
    txt = re.sub(r"/\*.*?\*/", "", open(path, encoding="utf-8", errors="replace").read(), flags=re.S)
    m = re.search(r"^\s*module\s+\w+\s*(?:#\s*\(.*?\))?\s*\((.*?)\)\s*;", txt, re.S | re.M)
    if not m:
        return []
    out = []
    for line in m.group(1).splitlines():
        mm = re.match(r"\s*(input|output|inout)\b(.*)", line)
        if not mm:
            continue
        rest = mm.group(2)
        names = re.findall(r"[A-Za-z_]\w*", rest.split(",")[0])
        if names:
            out.append(names[-1])
    return out


def group_of(name):
    for pat, gname, rel, peer in GROUPS:
        if re.search(pat, name):
            return gname, rel, peer
    return "其它", "未归类信号（需人工梳理）", "-"


def build():
    cards = []
    for mod in ORDER:
        p = os.path.join(SRC, mod + ".sv")
        if not os.path.exists(p):
            continue
        ports = parse_ports(p)
        buckets = {}
        for n in ports:
            g = group_of(n)[0]
            buckets.setdefault(g, []).append(n)
        kind, role, peer = ROLE.get(mod, ("", "", None))
        rows = []
        for gname, sigs in sorted(buckets.items(), key=lambda kv: -len(kv[1])):
            rel, gpeer = "", ""
            for pat, gn, r, pe in GROUPS:
                if gn == gname:
                    rel, gpeer = r, pe
                    break
            rel = REL_OVERRIDE.get((mod, gname), rel)
            ex = "、".join(f"<code>{html.escape(s)}</code>" for s in sigs[:4])
            more = f" <span class='more'>+{len(sigs)-4}</span>" if len(sigs) > 4 else ""
            rows.append(f'<tr><td class="g">{html.escape(gname)}</td><td class="s">{ex}{more}</td>'
                        f'<td class="f">{html.escape(rel)}</td><td class="p">{html.escape(gpeer)}</td></tr>')
        cards.append(f"""<section class="card k-{kind}">
<h3><span class="badge">{kind}</span>{mod}<span class="cnt">{len(ports)} 端口 / {len(buckets)} 组</span></h3>
<p class="role">{role}</p>
<table><thead><tr><th>接口组</th><th>信号（示例）</th><th>与对端的关系</th><th>对端模块</th></tr></thead>
<tbody>{''.join(rows)}</tbody></table></section>""")
    return cards


CSS = """*{box-sizing:border-box}body{margin:0;padding:28px 32px;background:#0f1419;color:#e6edf3;
font:14px/1.6 -apple-system,"Segoe UI","Microsoft YaHei",sans-serif}
h1{font-size:22px;margin:0 0 6px}h1 small{font-weight:400;color:#8b949e;font-size:13px;margin-left:8px}
.note{color:#8b949e;font-size:12.5px;margin:0 0 18px}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(600px,1fr));gap:16px;margin-top:22px}
.card{background:#161b22;border:1px solid #30363d;border-radius:10px;padding:14px 16px}
.card.k-配置{border-left:3px solid #d29922}.card.k-事件{border-left:3px solid #8957e5}
.card.k-输出{border-left:3px solid #2ea043}.card.k-总线{border-left:3px solid #1f6feb}
.card.k-顶层{border-left:3px solid #f85149}
h3{margin:0 0 4px;font-size:15px;display:flex;align-items:center;gap:8px}
.badge{font-size:11px;padding:1px 7px;border-radius:20px;background:#21262d;color:#8b949e;font-weight:400}
.cnt{margin-left:auto;font-size:11.5px;color:#8b949e;font-weight:400}
.role{margin:0 0 10px;color:#8b949e;font-size:12.5px}
table{width:100%;border-collapse:collapse;font-size:12.5px}
th{text-align:left;color:#8b949e;font-weight:500;border-bottom:1px solid #30363d;padding:5px 6px}
td{padding:6px;border-bottom:1px solid #21262d;vertical-align:top}
td.g{color:#58a6ff;white-space:nowrap;font-weight:500}
td.s code{background:#0d1117;padding:1px 5px;border-radius:4px;font-size:11.5px;color:#7ee787}
td.f{color:#c9d1d9}td.p{color:#d29922;white-space:nowrap}
.more{color:#8b949e;font-size:11px}
@media(prefers-color-scheme:light){body{background:#f6f8fa;color:#1f2328}
.card{background:#fff;border-color:#d0d7de}.badge{background:#eff2f5;color:#59636e}
td.s code{background:#f6f8fa;color:#0550ae}th{border-color:#d0d7de;color:#59636e}
td{border-color:#eff2f5}
td.f{color:#1f2328}td.g{color:#0550ae}td.p{color:#7d4e00}
.role,.note,.cnt,.more{color:#59636e}}"""


def main():
    cards = build()
    doc = f"""<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>EFHI-03 预处理 IP —— 接口组视图</title><style>{CSS}</style></head><body>
<h1>EFHI-03 预处理 IP：接口组视图<small>每个模块的接口信号组 · 与对端模块的关系</small></h1>
<p class="note">按「交互类别」归并：总线接口 / 模块间数据流 / 配置（来自 ctrl_regs，只读）/ 控制握手 / 状态上报 / 时钟复位。
信号名从 <code>rtl/rtl/*.sv</code> 自动解析（<code>tools/gen_if_map.py</code>）；关系描述见 GROUPS 与 REL_OVERRIDE 两张表。<br>
<b>v2 口径（2026-10-16）</b>：APS 输入 <b>4K 3840×2160</b>（<code>aps_stride</code> = 11520、整行 360 beat），<b>4K→720P 3×3 面积平均 resize 在 FPGA 内做</b>（<code>ldr_path</code>，<code>FLAGS[2] = RESIZE3X3</code>；关闭时逐字节等同旧路径），LDR 输出仍为 <b>ROI 800×600 uint8</b>；预算 <b>66.7 ms（15 fps）</b>。</p>
<div class="grid">{''.join(cards)}</div>
</body></html>"""
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(doc)
    print(f"[生成] {OUT}  ({len(doc)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
