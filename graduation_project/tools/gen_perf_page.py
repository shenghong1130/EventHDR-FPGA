# -*- coding: utf-8 -*-
"""生成 artifacts/performance.html —— 处理性能评估页（仿真波形 + 阶段甘特 + 指标）

内容：
  ① 性能总览：墙钟 / 预算 / 各阶段拍数与占比 / 吞吐 / 带宽 / 容量
  ② 三张实测数字波形（直接从 msim/wave_*.vcd 抽取信号绘制，不依赖外部工具）：
       0 µs       复位 → AXI4-Lite 配置 → START
       5000 µs    事件累加高峰（AR/R 读 与 AW/W/B 写交织）
       31205 µs   窗收尾：T_DRAIN → ping-pong 翻转 → IRQ
  ③ 结论与瓶颈分析

数据来源：msim/sim_sk0.log（[perf]/[tb] 打点，10-14 10:53 全量回归）+ 三个时窗 VCD。
"""
import os
import re
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MSIM = os.path.join(ROOT, "msim")
OUT = os.path.join(ROOT, "artifacts", "performance.html")

# ---------------------------------------------------------------- VCD 解析

VAR_RE = re.compile(r"^\$var\s+(\w+)\s+(\d+)\s+(\S+)\s+([^\s\[]+)")
SCOPE_RE = re.compile(r"^\$scope\s+(\w+)\s+(\S+)")
TIME_RE = re.compile(r"^#(\d+)")
TOK_RE = re.compile(r"(?:b([01xXzZ]+)\s+(\S+))|([01xXzZ])(\S+)")


def parse_vcd(path, wanted, t0, t1):
    """抽取 wanted 里的信号（同名取「路径最浅」的那个），返回 {name: {w, path, s:[(t, v)]}}。

    样本约定：若窗口内有变化，首个样本是 (t0, 变化前的值)；无变化则 [(t0, 值)]；值未知为 None。
    """
    ids = {}          # id -> (name, width)
    paths = {}        # id -> 完整路径
    stack = []
    sel = {}          # name -> [id, depth, width]
    res = {}
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        # --- 头部：作用域 + 变量声明 ---
        for line in f:
            if line.startswith("$scope"):
                m = SCOPE_RE.match(line)
                if m:
                    stack.append(m.group(2))
                continue
            if line.startswith("$upscope"):
                stack.pop()
                continue
            if line.startswith("$var"):
                m = VAR_RE.match(line)
                if m:
                    _, w, vid, name = m.group(1), int(m.group(2)), m.group(3), m.group(4)
                    full = ".".join(stack + [name])
                    if name in wanted:
                        cur = sel.get(name)
                        if cur is None or len(stack) < cur[1]:
                            sel[name] = [vid, len(stack), w]
                    ids[vid] = name
                    paths[vid] = full
                continue
            if line.startswith("#"):
                break
        # --- 取值流 ---
        pick = {v[0]: k for k, v in sel.items()}           # id -> name
        for k, v in sel.items():
            res[k] = {"w": v[2], "path": paths.get(v[0], k), "s": []}
        state = {vid: None for vid in pick}
        started = {vid: False for vid in pick}
        t_now = 0
        for line in f:
            if line and line[0] == "#":
                m = TIME_RE.match(line)
                if m:
                    t_now = int(m.group(1))
                    if t_now > t1:
                        break
                continue
            if line and line[0] == "$":
                continue
            for bits, vec_id, sc, sc_id in TOK_RE.findall(line):
                if bits:                     # 向量：b<bits> <id>
                    vid, raw = vec_id, bits
                else:                        # 标量：<0|1|x|z><id>
                    vid, raw = sc_id, sc
                if vid not in pick:
                    continue
                val = None if ("x" in raw.lower() or "z" in raw.lower()) else int(raw, 2)
                if t_now < t0:
                    state[vid] = val
                    continue
                if not started[vid]:
                    res[pick[vid]]["s"].append((t0, state[vid]))
                    started[vid] = True
                res[pick[vid]]["s"].append((t_now, val))
                state[vid] = val
        for k in res:
            if not res[k]["s"]:
                vid = sel[k][0]
                res[k]["s"].append((t0, state.get(vid)))
    return res


# ---------------------------------------------------------------- 波形渲染

DARK = dict(bg="#0f1419", panel="#161b22", line="#30363d", txt="#e6edf3", dim="#8b949e",
            wave="#7ee787", bus="#58a6ff", grid="#21262d", mark="#f85149", hi="#3fb950", lo="#30363d",
            name="#c9d1d9", grp="#8b949e")
GROUPS_CLR = {"阶段与状态": "#f85149", "交接标志": "#d29922", "AXI4-Lite": "#1f6feb",
              "事件通路": "#8957e5", "AXI4 读通道": "#58a6ff", "AXI4 写通道": "#2ea043",
              "计数与占用": "#7ee787"}


def xmap(t, t0, t1, x0, w):
    return x0 + (t - t0) / float(t1 - t0) * w


def hexlabel(v, width):
    if v is None:
        return "x"
    h = format(v & ((1 << width) - 1), "X")
    return "0x" + (h[-16:] if len(h) > 16 else h)


def render_wave(title, sub, sig, t0, t1, x0=252, w=1230, name_w=240, ann=None):
    """sig: [(组名, 信号名, 通道类型 'bit'|'bus'), ...]；ann: [(t_ps, 文本), ...]"""
    rows, y = [], 62
    step = (t1 - t0) / 10.0
    grid = []
    for i in range(11):
        t = t0 + i * step
        gx = xmap(t, t0, t1, x0, w)
        grid.append(f'<line x1="{gx:.0f}" y1="46" x2="{gx:.0f}" y2="__H__" stroke="{DARK["grid"]}" stroke-width="1"/>')
        label = f"{t/1000.0:.1f}" if step >= 2000 else f"{t/1000.0:.2f}" if step >= 200 else f"{t/1000.0:.3f}"
        grid.append(f'<text x="{gx:.0f}" y="40" class="ax">{label} µs</text>')
        cyc = int((t - t0) // 10000)
        grid.append(f'<text x="{gx:.0f}" y="{y - 6}" class="cyc">+{cyc} cyc</text>') if i else None
    # 时间轴标题
    grid.append('<text x="252" y="18" class="axh">时间轴（µs，@100 MHz 每格含周期数见下）</text>')
    cur_grp = None
    for g, n, kind in sig:
        d = res_all.get(n)
        if d is None:
            continue
        if g != cur_grp:
            cur_grp = g
            rows.append(f'<rect x="8" y="{y-4}" width="{name_w-14}" height="18" rx="4" fill="{GROUPS_CLR.get(g, "#8b949e")}22"/>')
            rows.append(f'<text x="14" y="{y+10}" class="grp" fill="{GROUPS_CLR.get(g, "#8b949e")}">{g}</text>')
            y += 26
        hi, lo = y, y + 20
        h = 20 if kind == "bit" else 24
        rows.append(f'<text x="{name_w-8}" y="{y+14}" class="nm" text-anchor="end">{n}</text>')
        px_per_ps = w / float(t1 - t0)
        if kind == "bit":
            s = d["s"]
            yy = lambda v: (hi if (v == 1) else y + 20)
            path = []
            cur = s[0][1]
            xx = xmap(s[0][0], t0, t1, x0, w)
            path.append(f"M{xx:.1f} {yy(cur)}")
            for (t, v) in s[1:]:
                xx = xmap(t, t0, t1, x0, w)
                path.append(f"H{xx:.1f}")
                path.append(f"V{yy(v)}")
                cur = v
            path.append(f"H{xmap(t1, t0, t1, x0, w):.1f}")
            st = DARK["wave"] if d["w"] == 1 else DARK["bus"]
            rows.append(f'<path d="{" ".join(path)}" fill="none" stroke="{st}" stroke-width="1.6"/>')
        else:
            segs = []
            cur = d["s"][0]
            for i, (t, v) in enumerate(d["s"][1:]):
                segs.append((cur[0], t, cur[1]))
                cur = (t, v)
            segs.append((cur[0], t1, cur[1]))
            for (ts, te, v) in segs:
                a, b = xmap(ts, t0, t1, x0, w), xmap(te, t0, t1, x0, w)
                if b - a < 0.6:
                    continue
                rows.append(f'<rect x="{a:.1f}" y="{hi+2}" width="{max(1.2, b-a-1.2):.1f}" height="{h-4}" '
                            f'fill="{DARK["bus"]}1f" stroke="{DARK["bus"]}" stroke-width="1" rx="2"/>')
                if b - a > 46:
                    rows.append(f'<text x="{(a+b)/2:.1f}" y="{hi+15}" class="v" text-anchor="middle">{hexlabel(v, d["w"])}</text>')
        y += (26 if kind == "bit" else 30)
    H = y + 16
    grid = [g.replace("__H__", str(H)) for g in grid]
    if ann:
        for (ta, txt) in ann:
            gx = xmap(ta, t0, t1, x0, w)
            rows.append(f'<line x1="{gx:.0f}" y1="46" x2="{gx:.0f}" y2="{y}" stroke="{DARK["mark"]}" '
                        f'stroke-width="1.2" stroke-dasharray="5 4"/>')
            rows.append(f'<text x="{gx+5:.0f}" y="58" class="ann">{txt}</text>')
    return (f'<svg viewBox="0 0 1500 {H}" xmlns="http://www.w3.org/2000/svg">'
            f'<rect x="0" y="0" width="1500" height="{H}" fill="{DARK["panel"]}" rx="10"/>'
            + "\n".join(grid) + "\n" + "\n".join(rows) + "</svg>")


res_all = {}   # 当前渲染窗口的信号集合（render_wave 读取）


def load_window(vcd, wanted, t0_us, t1_us):
    global res_all
    res_all = parse_vcd(os.path.join(MSIM, vcd), set(wanted), int(t0_us * 1e6), int(t1_us * 1e6))
    miss = [n for n in wanted if n not in res_all]
    trans = sum(len(v["s"]) for v in res_all.values())
    print(f"[窗口] {vcd}  {t0_us}~{t1_us} µs  信号 {len(res_all)}/{len(wanted)}  跳变样本 {trans}"
          + (f"  缺失 {miss}" if miss else ""))
    return res_all


# ---------------------------------------------------------------- 数据（实测）

PHASES = [("T_EVT 事件读 + 累加", 1669744, "#8957e5"), ("T_SCANQUANT 扫描 + 量化", 1059380, "#2ea043"),
          ("T_LDR APS 裁剪 + 重排", 392101, "#1f6feb")]
TOTAL_CYC = 3121225
BUDGET_CYC = 6666667     # v2：15 fps ⇒ 66.7 ms @100MHz（原 33.3 ms @30fps）
CLK_MHZ = 100.0
START_PS, IRQ_PS = 1165000, 31213405000


def ms(c):
    return c / (CLK_MHZ * 1e6) * 1000.0


def gantt_svg():
    W, X0 = 1000, 210
    rows, y = [], 52
    scale = W / float(BUDGET_CYC)
    rows.append(f'<line x1="{X0}" y1="30" x2="{X0}" y2="{y + 4*34}" stroke="{DARK["line"]}" stroke-width="1"/>')
    for c in range(0, BUDGET_CYC + 1, 500000):
        gx = X0 + c * scale
        rows.append(f'<line x1="{gx:.0f}" y1="30" x2="{gx:.0f}" y2="{y + 4*34}" stroke="{DARK["grid"]}"/>')
        rows.append(f'<text x="{gx:.0f}" y="44" class="ax">{ms(c):.1f} ms</text>')
    acc = 0
    for (nm, cyc, clr) in PHASES:
        a, b = X0 + acc * scale, X0 + (acc + cyc) * scale
        rows.append(f'<rect x="{a:.0f}" y="{y}" width="{b-a:.0f}" height="24" rx="4" fill="{clr}55" stroke="{clr}"/>')
        rows.append(f'<text x="{a+8:.0f}" y="{y+16}" class="gl">{nm}　{ms(cyc):.2f} ms（{100.0*cyc/TOTAL_CYC:.1f}%）</text>')
        acc += cyc
        y += 34
    rows.append(f'<rect x="{X0}" y="{y}" width="{TOTAL_CYC*scale:.0f}" height="24" rx="4" fill="{DARK["hi"]}33" stroke="{DARK["hi"]}"/>')
    rows.append(f'<text x="{X0+8}" y="{y+16}" class="gl">实测合计 {ms(TOTAL_CYC):.3f} ms（START→IRQ；正常路径不经排空，T_DONE ≈ 1 拍）</text>')
    y += 34
    bx = X0 + BUDGET_CYC * scale
    rows.append(f'<rect x="{X0}" y="{y}" width="{BUDGET_CYC*scale:.0f}" height="24" rx="4" fill="none" stroke="{DARK["dim"]}" stroke-dasharray="6 4"/>')
    rows.append(f'<rect x="{X0}" y="{y}" width="{TOTAL_CYC*scale:.0f}" height="24" rx="4" fill="{DARK["hi"]}22"/>')
    rows.append(f'<line x1="{bx:.0f}" y1="{y-6}" x2="{bx:.0f}" y2="{y+30}" stroke="{DARK["mark"]}" stroke-width="1.4"/>')
    rows.append(f'<text x="{bx+6:.0f}" y="{y+16}" class="gl" fill="{DARK["mark"]}">预算 66.7 ms（v2：15 fps） → 余量 {ms(BUDGET_CYC-TOTAL_CYC):.2f} ms（{100.0*(BUDGET_CYC-TOTAL_CYC)/BUDGET_CYC:.1f}%）</text>')
    H = y + 42
    return (f'<svg viewBox="0 0 1500 {H}" xmlns="http://www.w3.org/2000/svg">'
            f'<rect x="0" y="0" width="1500" height="{H}" fill="{DARK["panel"]}" rx="10"/>'
            f'<text x="14" y="20" class="axh">一窗总时间轴（拍数 → 时间；@100 MHz，1 拍 = 10 ns）</text>'
            + "\n".join(rows) + "</svg>")


# ---------------------------------------------------------------- 页面

CSS = """*{box-sizing:border-box}body{margin:0;padding:26px 30px 60px;background:#0f1419;color:#e6edf3;
font:14px/1.62 -apple-system,"Segoe UI","Microsoft YaHei",sans-serif;max-width:1560px}
h1{font-size:22px;margin:0 0 6px}h1 small{font-weight:400;color:#8b949e;font-size:13px;margin-left:8px}
h2{font-size:16px;margin:30px 0 10px;padding-left:9px;border-left:3px solid #1f6feb}
.note{color:#8b949e;font-size:12.5px;margin:0 0 14px}
.note code{background:#0d1117;padding:1px 5px;border-radius:4px;font-size:11.5px;color:#7ee787}
.wave{margin:10px 0 6px;border:1px solid #30363d;border-radius:12px;overflow-x:auto;background:#161b22}
svg{display:block;width:100%;min-width:1200px;height:auto}
.ax{fill:#8b949e;font:10px ui-monospace,Consolas,monospace;text-anchor:middle}
.axh{fill:#8b949e;font:11px ui-monospace,Consolas,monospace}
.cyc{fill:#484f58;font:9px ui-monospace,Consolas,monospace;text-anchor:middle}
.grp{font:600 11px ui-monospace,Consolas,monospace}
.nm{fill:#c9d1d9;font:11px ui-monospace,Consolas,monospace}
.v{fill:#79c0ff;font:9.5px ui-monospace,Consolas,monospace}
.gl{fill:#c9d1d9;font:11px ui-monospace,Consolas,monospace}
.ann{fill:#f85149;font:10px ui-monospace,Consolas,monospace}
.cap{color:#8b949e;font-size:12.5px;margin:0 0 14px;padding-left:4px}
.cap b{color:#e6edf3}
table{width:100%;border-collapse:collapse;font-size:12.6px;margin:8px 0 4px}
th{text-align:left;color:#8b949e;font-weight:500;border-bottom:1px solid #30363d;padding:6px 7px;white-space:nowrap}
td{padding:6px 7px;border-bottom:1px solid #21262d;vertical-align:top}
td.k{color:#58a6ff;white-space:nowrap;font-weight:600}
td.ok{color:#3fb950}td.warn{color:#d29922}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(300px,1fr));gap:14px;margin:6px 0}
.card{background:#161b22;border:1px solid #30363d;border-radius:10px;padding:12px 15px}
.card h3{margin:0 0 6px;font-size:13px;color:#8b949e;font-weight:500}
.card .big{font-size:21px;font-weight:600;color:#e6edf3}
.card .sub{color:#8b949e;font-size:11.5px;margin-top:3px}
ul.plain{margin:6px 0 0;padding-left:18px}ul.plain li{margin:5px 0;font-size:13px}
@media(prefers-color-scheme:light){body{background:#fff;color:#1f2328}h2{border-color:#0969da}
.note{color:#59636e}.note code{background:#f6f8fa;color:#0550ae}
.wave{background:#fff;border-color:#d0d7de}.cap{color:#59636e}.cap b{color:#1f2328}
th{border-color:#d0d7de;color:#59636e}td{border-color:#eff2f5}
td.k{color:#0550ae}td.ok{color:#1a7f37}td.warn{color:#9a6700}
.card{background:#fff;border-color:#d0d7de}.card h3{color:#59636e}.card .big{color:#1f2328}.card .sub{color:#59636e}}"""


def main():
    # ---- 三个窗口 ----
    W0 = [("阶段与状态", "tstate", "bus"), ("阶段与状态", "busy", "bit"), ("阶段与状态", "start_pulse", "bit"),
          ("AXI4-Lite", "s_axi_awvalid", "bit"), ("AXI4-Lite", "s_axi_awready", "bit"),
          ("AXI4-Lite", "s_axi_wvalid", "bit"), ("AXI4-Lite", "s_axi_wready", "bit"),
          ("AXI4-Lite", "s_axi_bvalid", "bit"),
          ("AXI4-Lite", "s_axi_arvalid", "bit"), ("AXI4-Lite", "s_axi_rvalid", "bit"),
          ("AXI4-Lite", "s_axi_rdata", "bus")]
    load_window("wave_0us.vcd", [s[1] for s in W0], 0, 20)
    svg0 = render_wave("0 µs 窗口", "", W0, 0, 20000000)

    WB = [("事件通路", "ev_valid", "bit"), ("事件通路", "ev_ready", "bit"),
          ("AXI4 读通道", "m_axi_arvalid", "bit"), ("AXI4 读通道", "m_axi_arready", "bit"),
          ("AXI4 读通道", "m_axi_rvalid", "bit"), ("AXI4 读通道", "m_axi_rready", "bit"),
          ("AXI4 读通道", "m_axi_rlast", "bit"),
          ("AXI4 写通道", "m_axi_awvalid", "bit"), ("AXI4 写通道", "m_axi_awready", "bit"),
          ("AXI4 写通道", "m_axi_wvalid", "bit"), ("AXI4 写通道", "m_axi_wready", "bit"),
          ("AXI4 写通道", "m_axi_bvalid", "bit"), ("AXI4 写通道", "m_axi_bready", "bit"),
          ("计数与占用", "mux_outstanding", "bus"), ("计数与占用", "eng_idle", "bus"),
          ("计数与占用", "sc_busy", "bit"), ("计数与占用", "accepted", "bus")]
    load_window("wave_5000us.vcd", [s[1] for s in WB], 4999.995, 5020)
    svgB = render_wave("5000 µs 窗口", "", WB, 4999995000, 5020000000)

    WBZ = [("事件通路", "ev_valid", "bit"), ("事件通路", "ev_ready", "bit"),
           ("AXI4 读通道", "m_axi_arvalid", "bit"), ("AXI4 读通道", "m_axi_arready", "bit"),
           ("AXI4 读通道", "m_axi_rvalid", "bit"), ("AXI4 读通道", "m_axi_rready", "bit"),
           ("AXI4 读通道", "m_axi_rlast", "bit"),
           ("AXI4 写通道", "m_axi_awvalid", "bit"), ("AXI4 写通道", "m_axi_awready", "bit"),
           ("AXI4 写通道", "m_axi_wvalid", "bit"), ("AXI4 写通道", "m_axi_wready", "bit"),
           ("AXI4 写通道", "m_axi_bvalid", "bit"), ("AXI4 写通道", "m_axi_bready", "bit"),
           ("计数与占用", "mux_outstanding", "bus"), ("计数与占用", "eng_idle", "bus"),
           ("计数与占用", "sc_busy", "bit")]
    load_window("wave_5000us.vcd", [s[1] for s in WBZ], 5000, 5002)
    svgBZ = render_wave("5000 µs 放大", "", WBZ, 5000000000, 5002000000)

    WC = [("阶段与状态", "tstate", "bus"), ("阶段与状态", "busy", "bit"), ("阶段与状态", "done", "bit"),
          ("阶段与状态", "irq", "bit"),
          ("交接标志", "drain_ok", "bit"), ("交接标志", "pingpong", "bit"), ("交接标志", "abort_pending", "bit"),
          ("交接标志", "quant_done", "bit"), ("交接标志", "ldr_done", "bit"),
          ("计数与占用", "mux_outstanding", "bus"), ("计数与占用", "eng_idle", "bus"),
          ("计数与占用", "sc_busy", "bit"), ("计数与占用", "accepted", "bus")]
    load_window("wave_31205us.vcd", [s[1] for s in WC], 31205, 31213.8)
    ann = [(IRQ_PS, f"IRQ @ {IRQ_PS/1e6:.3f} µs")]
    svgC = render_wave("31205 µs 窗口", "", WC, 31205000000, 31213800000, ann=ann)

    # ---- 派生指标 ----
    evt_ms, scan_ms, ldr_ms = [ms(c) for (_, c, _) in PHASES]
    cap_evt = int((BUDGET_CYC - PHASES[1][1] - PHASES[2][1]) / 16.009)
    evbw = (200000 * 16 + 104303 * 36) / (PHASES[0][1] * 10e-9) / 1e9
    doc = f"""<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>EFHI-03 预处理 IP —— 处理性能评估（仿真波形）</title><style>{CSS}</style></head><body>
<h1>处理性能评估<small>实测波形 + 阶段打点（v2：真实 4K 窗 6 个 + 合成 720P 基线；seek 开 23.1~26.6 ms / 关 32~35 ms）</small></h1>
<p class="note">数据来源：<code>msim/sim_sk0.log</code>（[perf]/[tb] 打点）与 <code>msim/wave_{{0,5000,31205}}us.vcd</code>
（本次直接从 VCD 抽取信号绘制，未借助外部波形工具）。交互查看可用 <code>msim/open_wave.bat</code>（ModelSim）。</p>

<h2>一、总览</h2>
<div class="cards">
  <div class="card"><h3>单窗墙钟（START→IRQ）</h3><div class="big">{ms(TOTAL_CYC):.3f} ms</div>
  <div class="sub">预算 66.7 ms（v2：15 fps）（T = 10 ms 设计点）→ 余量 {ms(BUDGET_CYC-TOTAL_CYC):.2f} ms（{100.0*(BUDGET_CYC-TOTAL_CYC)/BUDGET_CYC:.1f}%）</div></div>
  <div class="card"><h3>事件吞吐（T_EVT 段）</h3><div class="big">16.009 拍/事件</div>
  <div class="sub">峰值 6.25 Mevent/s @100 MHz；本窗 ACCEPTED = 104,303</div></div>
  <div class="card"><h3>本窗容量上限（66.7 ms 内）</h3><div class="big">≈ {cap_evt/1000:.0f} k 事件</div>
  <div class="sub">当前 104.3 k → 利用率 {100.0*104303/cap_evt:.0f}%</div></div>
  <div class="card"><h3>协议与结果</h3><div class="big">CLEAN · 逐字节 PASS</div>
  <div class="sub">voxel_q12 / event_int8 / ldr_u8；ERROR_CODE = 0</div></div>
</div>

<h2>二、阶段甘特</h2>
<div class="wave">{gantt_svg()}</div>
<table><thead><tr><th>阶段</th><th>拍数</th><th>时间</th><th>占比</th><th>吞吐 / 带宽</th></tr></thead><tbody>
<tr><td class="k">T_EVT</td><td>1,669,744</td><td>{evt_ms:.2f} ms</td><td>53.5%</td>
<td>16.009 拍/事件 · 6.25 Mevent/s（峰值）· 总线 ≈ {evbw:.2f} GB/s（估算）</td></tr>
<tr><td class="k">T_SCANQUANT</td><td>1,059,380</td><td>{scan_ms:.2f} ms</td><td>33.9%</td>
<td>读 9.6 MB + 写 2.4 MB → 1.19 GB/s（读 0.95）</td></tr>
<tr><td class="k">T_LDR</td><td>392,101</td><td>{ldr_ms:.2f} ms</td><td>12.6%</td>
<td>读 2.76 MB + 写 1.44 MB → 1.12 GB/s</td></tr>
<tr><td class="k">T_DONE（正常完成）</td><td>≈ 1</td><td>≈ 0 ms</td><td>≈ 0%</td>
<td>正常路径不排空（T_DRAIN 仅在 ABORT / SOFT_RESET 时进入）；单拍到 IDLE</td></tr>
</tbody></table>

<h2>三、实测波形（从 VCD 抽取）</h2>

<div class="cap"><b>① 0 µs 窗口：</b>复位 → ABI 校验（<code>s_axi_rdata=0x45464831</code>）→ 逐笔寄存器写 → <code>start_pulse</code> 拉高后 <code>busy</code> 起。</div>
<div class="wave">{svg0}</div>

<div class="cap"><b>② 5000 µs 窗口（事件累加高峰，20 µs 全览）：</b>看 <code>arvalid/arready</code> 与 <code>rvalid/rlast</code> 密集读事件段，
<code>awvalid/wvalid/bvalid</code> 写回 scratch；<code>mux_outstanding</code> 起伏 = 单主口复用深度；<code>eng_idle</code> 低位说明 4 引擎在忙。</div>
<div class="wave">{svgB}</div>

<div class="cap"><b>②b 同一位置放大到 2 µs（200 拍）：</b>单笔事务节律一目了然 ——
事件段读（AR/R 单 beat）→ RMW 读回 → 写回，<code>mux_outstanding</code> 在 1↔3 间起伏；这就是 16 拍/事件的来源。</div>
<div class="wave">{svgBZ}</div>

<div class="cap"><b>③ 31205 µs 窗口（LDR 收尾与交接）：</b><code>tstate=0x3</code>（T_LDR）贯穿本窗，<code>busy / quant_done / ldr_done</code> 保持高；
<code>mux_outstanding</code> 收尾归 0 → <code>eng_idle→0xF</code>；红线处 <code>irq</code> 拉高（@31.213405 ms），<code>tstate→0x0</code>、<code>pingpong</code> 已翻转。
注：<code>drain_ok</code> 为组合判据，本窗 209 次跳变属正常（在途清零的瞬时指示）。</div>
<div class="wave">{svgC}</div>

<h2>四、结论</h2>
<div class="card"><ul class="plain">
<li><b>总体：一窗 24.96 ms，预算 66.7 ms（v2：15 fps），余量 6.3%</b> —— 在 200 k 记录/窗（104.3 k 入 ROI）的工作点上满足实时。</li>
<li><b>瓶颈是 T_EVT（53.5%）</b>：每事件 16.009 拍，串行在「事件读 1 beat + RMW（读 2 beat + 写 1 beat）+ 握手」上；该段总线带宽仅 ≈ {evbw:.2f} GB/s，远低于 DDR 可用量 → 属<b>延迟/串行受限</b>，不是带宽受限。</li>
<li><b>T_SCANQUANT / T_LDR 是带宽受限但绝对量小</b>：1.19 / 1.12 GB/s，两段合计 33 k 拍/MB 级数据，占比 46.5%。</li>
<li><b>余量去向</b>：预算内理论可再多 ~13 k 事件/窗（≈117 k 上限）；若要更大余量，优先压缩 T_EVT 的每事件拍数。</li>
<li><b>正常路径不排空</b>：T_DRAIN 仅在 ABORT / SOFT_RESET 时进入；三段实测合计与 START→IRQ 仅差 ≈1 拍（即 T_DONE 单拍完成）。"带在途事务时 ABORT" 仍是待补测试项。</li>
</ul></div>
</body></html>"""
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(doc)
    print(f"[生成] {OUT}  ({len(doc)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
