# -*- coding: utf-8 -*-
"""生成《AI 对话式开发实践 —— EFHI 事件相机 HDR 预处理 FPGA 项目》PPT"""
from pptx import Presentation
from pptx.util import Inches, Pt, Emu
from pptx.dml.color import RGBColor
from pptx.enum.text import PP_ALIGN, MSO_ANCHOR

BG      = RGBColor(0x0E, 0x14, 0x1F)
FG      = RGBColor(0xE8, 0xEE, 0xF6)
ACC     = RGBColor(0x3D, 0xD6, 0x8C)
WARN    = RGBColor(0xFF, 0xA5, 0x3D)
DIM     = RGBColor(0x8A, 0x9B, 0xB2)
CARD    = RGBColor(0x18, 0x22, 0x33)

prs = Presentation()
prs.slide_width = Inches(13.333)
prs.slide_height = Inches(7.5)
BLANK = prs.slide_layouts[6]


def new_slide():
    s = prs.slides.add_slide(BLANK)
    bg = s.shapes.add_shape(1, 0, 0, prs.slide_width, prs.slide_height)
    bg.fill.solid(); bg.fill.fore_color.rgb = BG
    bg.line.fill.background()
    bg.shadow.inherit = False
    return s


def txt(s, l, t, w, h, text, size=18, color=FG, bold=False, align=PP_ALIGN.LEFT,
        line_spacing=1.25):
    tb = s.shapes.add_textbox(Inches(l), Inches(t), Inches(w), Inches(h))
    tf = tb.text_frame
    tf.word_wrap = True
    tf.margin_left = 0; tf.margin_right = 0; tf.margin_top = 0; tf.margin_bottom = 0
    lines = text.split("\n")
    for i, ln in enumerate(lines):
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
        p.alignment = align
        p.line_spacing = line_spacing
        r = p.add_run(); r.text = ln
        r.font.size = Pt(size); r.font.color.rgb = color
        r.font.bold = bold; r.font.name = "微软雅黑"
    return tb


def title_bar(s, title, sub=""):
    bar = s.shapes.add_shape(1, 0, 0, prs.slide_width, Inches(0.9))
    bar.fill.solid(); bar.fill.fore_color.rgb = CARD
    bar.line.fill.background(); bar.shadow.inherit = False
    acc = s.shapes.add_shape(1, 0, 0, Inches(0.08), Inches(0.9))
    acc.fill.solid(); acc.fill.fore_color.rgb = ACC
    acc.line.fill.background(); acc.shadow.inherit = False
    txt(s, 0.45, 0.18, 9.5, 0.55, title, 26, FG, True)
    if sub:
        txt(s, 0.47, 1.05, 12.2, 0.4, sub, 13, DIM)


def bullets(s, l, t, w, items, size=15, gap=0.52):
    y = t
    for head, body in items:
        txt(s, l, y, w, 0.4, head, size + 1, ACC, True)
        y += 0.34
        if body:
            txt(s, l + 0.28, y, w - 0.28, 0.5, body, size, FG)
            y += gap
        else:
            y += 0.1


def cards(s, items, top=1.7, height=4.6, cols=0):
    """items: [(标题, 内容, 颜色)]"""
    n = len(items)
    cols = cols or n
    gap = 0.25
    total_w = 12.4
    cw = (total_w - gap * (cols - 1)) / cols
    for i, (h, b, col) in enumerate(items):
        row, c = divmod(i, cols)
        left = 0.45 + c * (cw + gap)
        t = top + row * (height + 0.2)
        card = s.shapes.add_shape(1, Inches(left), Inches(t), Inches(cw), Inches(height))
        card.fill.solid(); card.fill.fore_color.rgb = CARD
        card.line.color.rgb = col; card.line.width = Pt(1.5)
        card.shadow.inherit = False
        txt(s, left + 0.22, t + 0.2, cw - 0.44, 0.45, h, 16, col, True)
        txt(s, left + 0.22, t + 0.75, cw - 0.44, height - 0.9, b, 13, FG, line_spacing=1.3)


# ============================================================ 1 封面
s = new_slide()
band = s.shapes.add_shape(1, 0, Inches(2.1), prs.slide_width, Inches(2.6))
band.fill.solid(); band.fill.fore_color.rgb = CARD
band.line.fill.background(); band.shadow.inherit = False
txt(s, 0.9, 2.45, 11.5, 0.6, "AI 对话式开发实践", 40, ACC, True)
txt(s, 0.9, 3.2, 11.5, 0.5, "EFHI 事件相机 HDR 预处理 · FPGA 工程从瘫痪到交付", 22, FG)
txt(s, 0.9, 3.85, 11.5, 0.4,
    "XCZU11EG · Vivado 2020.1 · 远程板卡 + RC 联调", 14, DIM)
txt(s, 0.9, 6.4, 11.5, 0.4, "2026-11-25   |   全流程由 AI 对话驱动完成", 12, DIM)

# ============================================================ 2 产品定位
s = new_slide()
title_bar(s, "先搞清楚：这个项目到底在做什么", "从代码、文档、数据形态反推产品定位")
cards(s, [
    ("输入", "APS 相机 → LDR 帧（60~70 dB）\nDVS 事件相机 → 事件流（120+ dB）", ACC),
    ("FPGA 做的事", "LDR：ROI 裁剪 + 3×3 resize → 800×600 BGR → int8\nEvent：5 时间 bin 体素累积 → 800×600×5 → int8", ACC),
    ("NPU 做的事", "EventGuidedHDRReconstructor\nLDR + Event → HDR 图像", ACC),
], top=1.6, height=2.1, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.05), Inches(12.4), Inches(2.5))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = WARN; box.line.width = Pt(1.5)
box.shadow.inherit = False
txt(s, 0.7, 4.25, 12.0, 0.4, "关键认知：FPGA 不产生 HDR，它只是「搬运工」", 17, WARN, True)
txt(s, 0.7, 4.75, 11.9, 1.7,
    "高动态范围来自 DVS 的对数响应 + 无饱和特性（物理层）\n"
    "算法用事件积分把 APS 饱和区丢失的亮度【推断】回来（算法层）\n"
    "FPGA 只负责：把两路异构数据整理成 NPU 能吃的格式（同尺寸 / int8 / 时基对齐）\n"
    "⇒ 实测 PSNR 21.6 dB：能让过曝区「有内容」，但不能保证「数值准确」",
    13, FG, line_spacing=1.45)

# ============================================================ 3 全过程时间线
s = new_slide()
title_bar(s, "AI 对话式开发全过程", "一条时间线看完全部工作")
steps = [
    ("① 问题定位", "LDR 42.5%\n字节错"),
    ("② 反复试错", "6 次修复\n全部无效"),
    ("③ 找到真因", "改错了文件\nip_repo ≠ ipshared"),
    ("④ 工程瘫痪", "BD 路径 / cache\n/ ILA 全崩"),
    ("⑤ 工程重建", "2020b 骨架\n→ 15 组件"),
    ("⑥ 时序突破", "max_fanout\n一行解决"),
    ("⑦ 上板验证", "PCIe x4\nMSI 通"),
    ("⑧ 交付打包", "bit + XSA\n+ 文档"),
]
n = len(steps)
w = 12.4 / n
for i, (h, b) in enumerate(steps):
    left = 0.45 + i * w
    col = ACC if i >= 5 else (WARN if i in (1, 3) else DIM)
    dot = s.shapes.add_shape(9, Inches(left + w/2 - 0.11), Inches(2.55), Inches(0.22), Inches(0.22))
    dot.fill.solid(); dot.fill.fore_color.rgb = col
    dot.line.fill.background(); dot.shadow.inherit = False
    txt(s, left, 2.05, w, 0.35, h, 12, col, True, PP_ALIGN.CENTER)
    txt(s, left, 2.95, w, 0.9, b, 10.5, FG, False, PP_ALIGN.CENTER)
line = s.shapes.add_shape(1, Inches(0.6), Inches(2.64), Inches(12.1), Emu(12000))
line.fill.solid(); line.fill.fore_color.rgb = DIM
line.line.fill.background(); line.shadow.inherit = False

txt(s, 0.45, 4.3, 12.4, 2.2,
    "总耗时约 2 个工作日（含夜间构建），其中：\n"
    "   · 真正的技术突破只有 2 处：dm_cmd 改对文件（1 行逻辑）、dp_reset_n 加 max_fanout（1 行属性）\n"
    "   · 其余时间消耗在：工程环境损坏后的重建、Vivado 综合实现、反复的错误推断\n"
    "   · AI 贡献最大的是「并行分析 + 快速验证闭环」，代价最大的是「破坏性操作的不可逆性」",
    14, FG, line_spacing=1.5)

# ============================================================ 4 阶段一：六次无效修复
s = new_slide()
title_bar(s, "最贵的教训：改了 6 次，改的根本不是被编译的文件",
          "同一份 dm_cmd.sv 修了 6 版，LDR 错字节数一字不差（612,346）")
cards(s, [
    ("我改的文件", "fpga_11eg/ip_repo_2020/\nefhi_preprocess_1.0/src/\ndm_cmd.sv\n\n（从未参与编译）", WARN),
    ("工程实际编译的", "vivado_proj_.../bd/system/\nipshared/edd0/src/\ndm_cmd.sv\n\n（9,765 B 旧版）", ACC),
], top=1.75, height=2.4, cols=2)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.4), Inches(12.4), Inches(2.2))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.6, 12.0, 0.4, "识别方法（此后成为铁律）", 16, ACC, True)
txt(s, 0.7, 5.05, 11.9, 1.4,
    "① 去该 IP 的 OOC 综合日志里搜 “synthesizing module 'dm_cmd'”，看它读的绝对路径\n"
    "② 或直接看 runme.log 里的 `read_verilog` 命令行\n"
    "③ 改完后必须验证「文件大小/关键标志真的变了」，而不是「我改了」\n"
    "⇒ 最终答案：dm_cmd 需要的是 `to_bnd = 2048 − cur_addr[10:0]` 边界截断，11,299 B 那份",
    13, FG, line_spacing=1.45)

# ============================================================ 5 阶段二：工程瘫痪
s = new_slide()
title_bar(s, "第二贵的教训：破坏性操作让工程彻底打不开",
          "删 cache、改 BD 路径、删 ILA 又恢复 —— 三者叠加后无法恢复")
bullets(s, 0.6, 1.75, 5.9, [
    ("问题 1：BD 在工程外 + 路径错位", "BD 放在 migrate_2020p1/（工程外），其内部 gen_directory 是 \"../../../../\"，从该位置算 4 层 = 不存在的目录"),
    ("问题 2：ILA 的 xci 异常膨胀", "528 KB / 两个文件，C_NUM_OF_PROBES=1 却残留 PROBE1~1023 共 3,069 项无效配置"),
    ("问题 3：手工删 BD 组件后闪退", "只清了 components/nets，漏了 design_tree 里的节点索引"),
], size=13.5, gap=0.62)

box = s.shapes.add_shape(1, Inches(6.85), Inches(1.7), Inches(6.0), Inches(4.45))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 7.05, 1.9, 5.6, 0.4, "最后的解法：不在原工程上修", 15, ACC, True)
txt(s, 7.05, 2.4, 5.6, 3.6,
    "放弃 vivado_proj_2020c\n"
    "↓\n"
    "从 vivado_proj_2020b 的干净骨架出发\n"
    "（BD 在工程内、IP 在工程内、无相对路径）\n"
    "↓\n"
    "用 python 精确生成 15 组件 BD：\n"
    "  删 ILA ×2 + probe_cat + probe_one\n"
    "  同时清 design_tree / nets / interface_nets\n"
    "↓\n"
    "整套同步 18 个 RTL 文件（MD5 逐个核对）\n"
    "↓\n"
    "生成成功，overlaps 106,714 → 0",
    12.5, FG, line_spacing=1.35)
txt(s, 0.6, 6.4, 6.1, 0.9,
    "教训：环境损坏的恢复成本 ＞ 重建成本。\n工程出现 3 个以上叠加问题时，重建比修复快。", 13, WARN, True, line_spacing=1.3)

# ============================================================ 6 阶段三：时序突破
s = new_slide()
title_bar(s, "技术突破：一行属性解决 2.5 小时卡死的拥塞",
          "关键在于「先定位、不猜」")
cards(s, [
    ("错误推断 1", "以为是 wq_d 的 7,680 个 FF 造成拥塞\n→ 强制改 BRAM（RAMB18 +2，FF −7,600）\n→ overlaps 起点依然 106,714\n❌ 完全无效", WARN),
    ("错误推断 2", "以为是 set_clock_groups 缺失（hold 假违例）\n→ 查 v19 routed.dcp：hold 路径两端都在 clk_pl_0（同域）\n→ 实际 hold 只有 −0.021 ns\n❌ 判断错误", WARN),
    ("正确定位", "report_high_fanout_nets 第一名：\nu_core/u_axi_mux/dp_reset_n\n本文件 49 处使用，下游扇出上万\nreport_design_analysis：热点 Flop 密度 72%", ACC),
], top=1.7, height=2.5, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.5), Inches(12.4), Inches(2.1))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.7, 6.0, 0.4, "解法：1 行属性", 15, ACC, True)
txt(s, 0.7, 5.15, 6.0, 0.5, "(* max_fanout = 100 *) logic dp_reset_n;", 15, FG, True)
txt(s, 0.7, 5.75, 6.0, 0.7, "让综合器把复位信号复制成约百份，\n把单点连接摊开", 12, DIM)

txt(s, 7.0, 4.7, 5.7, 1.8,
    "效果：\n"
    "overlaps  106,714 → 0（完全收敛）\n"
    "WHS       −0.403 → +0.010（转正）\n"
    "布线耗时   2.5 小时未完成 → 40 分钟",
    13, FG, line_spacing=1.5)

# ============================================================ 7 阶段四：验证与上板
s = new_slide()
title_bar(s, "验证：从仿真到远程板卡的全闭环", "每一层都有独立判据，不靠「看起来对」")
cards(s, [
    ("仿真层", "absmax 打拍：改前改后\nabsmax / out_bytes / clip 全一致\nack 同步：4 次 ack → 4 次 pulse", ACC),
    ("板级功能", "LDR  : 0 / 1,440,000 差异\nDVS  : 0 / 2,400,000 差异\nSTATUS=0xCE  ERR=0", ACC),
    ("PCIe / XDMA", "LnkSta: 8GT/s x4\nBAR0[0] = 1fc00006\n1 H2C + 1 C2H + 16 IRQ", ACC),
    ("中断", "MSI 送达 RC：2/2 成功\nACK 回传：0/2（已知物理限制）", WARN),
], top=1.75, height=2.3, cols=4)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.35), Inches(12.4), Inches(2.3))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = WARN; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.55, 12.0, 0.4, "一个必须如实写进交付文档的「缺陷」", 15, WARN, True)
txt(s, 0.7, 5.0, 11.9, 1.5,
    "usr_irq_ack 是 XDMA 的 125 MHz 单拍脉冲（8 ns），irq_bridge 在 100 MHz 域（周期 10 ns）\n"
    "⇒ 脉冲比采样周期还窄，实测连续 2 次 0 捕获；三级同步只能消亚稳态，不能解决「采不到」\n"
    "⇒ 影响：ACK_CNT 读数偏小、中断吞吐受限；但 MSI 送达不受影响（req 靠超时兜底）\n"
    "⇒ 处理：不藏着，写进交付文档第 6 节「已知非故障」，避免软件侧误判为硬件故障",
    12.5, FG, line_spacing=1.35)

# ============================================================ 8 成果数据
s = new_slide()
title_bar(s, "成果：关键指标前后对比", "全部来自实测日志，无估算")
rows = [
    ("指标", "开始", "最终"),
    ("LDR 字节差异（stride=3840）", "612,346 / 1,440,000（42.5%）", "0 / 1,440,000"),
    ("DVS 字节差异", "未测通", "0 / 2,400,000"),
    ("布线 overlaps 起点", "106,714", "106,714 → 最终 0"),
    ("WNS / TNS", "−8.398 / 走不完", "−0.013 / −0.129"),
    ("WHS / THS", "−0.403 / −206", "+0.010 / 0.000"),
    ("bitstream", "RTSTAT-6 失败", "completed successfully"),
    ("PCIe 链路", "未验证", "Gen3 x4（实测）"),
    ("中断 MSI", "未验证", "2/2 送达"),
]
t = 1.65
for i, (a, b, c) in enumerate(rows):
    y = t + i * 0.52
    bgc = CARD if i == 0 else (BG if i % 2 else CARD)
    row = s.shapes.add_shape(1, Inches(0.45), Inches(y), Inches(12.4), Inches(0.48))
    row.fill.solid(); row.fill.fore_color.rgb = bgc
    row.line.fill.background(); row.shadow.inherit = False
    col = DIM if i == 0 else FG
    col2 = DIM if i == 0 else WARN
    col3 = DIM if i == 0 else ACC
    txt(s, 0.65, y + 0.1, 4.4, 0.35, a, 12.5, col, i == 0)
    txt(s, 5.1, y + 0.1, 3.6, 0.35, b, 12, col2, False)
    txt(s, 8.9, y + 0.1, 3.8, 0.35, c, 12, col3, i != 0)

# ============================================================ 9 AI 擅长什么
s = new_slide()
title_bar(s, "经验一：AI 在哪些环节真的提效", "这些都是人工做会很慢的事")
bullets(s, 0.6, 1.75, 12.0, [
    ("① 海量日志的快速归纳", "从 28 万行综合日志里定位 12-4739 / 8-448 / 15-3423，人工翻要很久"),
    ("② 跨文件症状关联", "把「LDR 错字节数完全固定」和「命令跨 4KB 边界」关联起来，这是 6 次失败后才建立的因果"),
    ("③ 并行诊断", "同时盯 overlaps 序列、CPU 占用、OOC 状态、RAM 曲线，判断「在算」还是「卡死」"),
    ("④ 文档沉淀", "把踩过的坑当场写成检查表、交接文档、交付包，不依赖人的记忆"),
    ("⑤ 远程操作闭环", "从 SSH 到板卡、从 JTAG 到 RC，脚本化执行并即时读回验证"),
], size=14, gap=0.92)

# ============================================================ 10 AI 的陷阱
s = new_slide()
title_bar(s, "经验二：AI 对话式开发的五个真实陷阱",
          "以下每条都真实发生过，不是假设")
rows = [
    ("改错文件却不自知", "6 次修复无效，每次都说「已修复」，因为没验证「工程实际编译的是哪份文件」"),
    ("破坏性操作不可逆", "删 cache、改 BD 路径、删 ILA 又恢复 → 工程彻底打不开，用户被迫中断"),
    ("过度自信的推断", "从路径名 3DGS 推断「3D 高斯泼溅」，实际是事件相机 HDR 重建"),
    ("陷入修复死循环", "工程 A 坏了去修 B，B 坏了又回来修 A，反复折腾数小时无进展"),
    ("把「能跑」当「正确」", "综合通过、时序过了就报告成功，直到用户问「TNS 还有问题」才发现 600 条路径违例"),
]
t = 1.7
for i, (a, b) in enumerate(rows):
    y = t + i * 0.98
    card = s.shapes.add_shape(1, Inches(0.45), Inches(y), Inches(12.4), Inches(0.88))
    card.fill.solid(); card.fill.fore_color.rgb = CARD
    card.line.fill.background(); card.shadow.inherit = False
    num = s.shapes.add_shape(9, Inches(0.65), Inches(y + 0.24), Inches(0.4), Inches(0.4))
    num.fill.solid(); num.fill.fore_color.rgb = WARN
    num.line.fill.background(); num.shadow.inherit = False
    txt(s, 0.65, y + 0.28, 0.4, 0.3, str(i + 1), 12, BG, True, PP_ALIGN.CENTER)
    txt(s, 1.25, y + 0.12, 3.4, 0.4, a, 14, WARN, True)
    txt(s, 4.8, y + 0.16, 7.8, 0.6, b, 12.5, FG)

# ============================================================ 11 方法论
s = new_slide()
title_bar(s, "经验三：沉淀出的可复用方法论", "已经写进项目规则与交付文档")
cards(s, [
    ("证据优先", "任何修改前先拿到：\n· 日志原文\n· 报告数值\n· 波形/寄存器\n\n「我觉得」不算证据", ACC),
    ("改完必须验证生效", "· 文件大小/关键标志变了吗\n· 综合报告的 FF/BRAM 变了吗\n· 日志里读的是哪个路径\n\n不能只看「命令执行成功」", ACC),
    ("小步 + 单变量", "一次只改一个维度，\n每次改完立刻构建验证。\n\n同时改 RTL + 约束 + BD，\n出问题无法归因", ACC),
    ("环境损坏即重建", "出现 3 个以上叠加问题\n（路径/cache/BD 结构），\n修复成本 > 重建成本。\n\n从干净骨架重来更快", ACC),
], top=1.75, height=2.6, cols=4)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.65), Inches(12.4), Inches(2.0))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.85, 12.0, 0.4, "时序排查的固定顺序（已验证有效）", 15, ACC, True)
txt(s, 0.7, 5.3, 11.9, 1.2,
    "overlaps 起点（>50,000 说明布局极度拥塞）\n"
    "→ report_high_fanout_nets（找第一名，加 max_fanout，成本最低收益最大）\n"
    "→ report_design_analysis -congestion（热点区域 + Flop 密度）\n"
    "→ report_timing -path_type full（拆 net/logic 占比，区分绕远 vs 真深逻辑）\n"
    "→ 最后才考虑改 RTL",
    12.5, FG, line_spacing=1.32)

# ============================================================ 12 协作模式
s = new_slide()
title_bar(s, "经验四：人和 AI 该怎么分工", "这次跑通的分工模式")
left_items = [
    ("人必须做的", "· 判断「哪个方向值得投入」\n· 叫停死循环（「你自己搞坏了」那一刻是关键转折）\n· 提供无法从代码推断的信息（RC 的 IP/账号、场景背景）\n· 验收最终功能（LDR/DVS 要看图对不对）"),
]
right_items = [
    ("AI 适合做的", "· 日志/报告的批量检索与归纳\n· 脚本化操作（构建、上板、比对）\n· 多线索并行监控\n· 把过程沉淀成文档"),
]
cards(s, [
    ("人", "判断方向、叫停、验收、提供外部信息", ACC),
    ("AI", "执行、检索、监控、记录、生成脚本", ACC),
    ("共同", "对「证据」做判断 —— 不猜、不跳步", WARN),
], top=1.75, height=1.9, cols=3)

txt(s, 0.6, 4.0, 12.2, 2.6,
    "这次最有效的一条协作习惯：\n"
    "   每次 AI 报告「已完成」时，追问一句「你怎么证明它生效了？」\n\n"
    "   这条追问直接暴露了两个重大问题：\n"
    "      · dm_cmd 改了 6 次，改的不是被编译的文件\n"
    "      · 综合「通过」了，但 TNS 还有 −194.6（600 条路径违例）\n\n"
    "反过来，AI 也应该主动给出可验证的证据（日志行号、报告数值、寄存器读数），\n"
    "而不是只给结论。",
    13.5, FG, line_spacing=1.45)

# ============================================================ 13 总结
s = new_slide()
title_bar(s, "总结", "")
cards(s, [
    ("做到了什么", "· 从瘫痪工程恢复到可交付\n· LDR/DVS 双双 0 差异\n· 时序从 −8.4 ns 到 −0.013 ns\n· PCIe Gen3 x4 + MSI 实测通\n· 完整交付包（bit/XSA/文档）", ACC),
    ("付出了什么", "· 2 个工作日\n· 一次工程环境被彻底搞坏\n· 6 次无效修复\n· 2 次错误的技术推断\n· 用户多次被迫中断纠偏", WARN),
    ("值得吗", "值得，但可以更便宜。\n\n如果一开始就遵守两条铁律：\n· 改文件前先确认被编译路径\n· 破坏性操作前先备份\n\n至少能省掉一半时间。", ACC),
], top=1.75, height=3.4, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(5.4), Inches(12.4), Inches(1.5))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(2); box.shadow.inherit = False
txt(s, 0.75, 5.6, 11.9, 1.1,
    "一句话：AI 对话式开发真正的价值不在「写代码快」，\n"
    "而在于「能在海量证据里持续追踪一条因果链」——\n"
    "但它同样会把错误放大得很快，所以「验证生效」必须成为每次修改的强制动作。",
    15, FG, True, PP_ALIGN.CENTER, 1.4)

# ============================================================ 14 结尾
s = new_slide()
txt(s, 0.9, 2.6, 11.5, 0.8, "谢谢", 44, ACC, True, PP_ALIGN.CENTER)
txt(s, 0.9, 3.6, 11.5, 0.5, "交付物：fpga_11eg/deliver_11eg_20261125/", 16, FG, False, PP_ALIGN.CENTER)
txt(s, 0.9, 4.15, 11.5, 0.5, "bit + XSA + 测试流程 + 版本矩阵与已知风险", 14, DIM, False, PP_ALIGN.CENTER)

out = r"d:/1.Project/3DGS/DVS_camera/efhi_opt_ai/docs/AI对话式开发实践_EFHI项目.pptx"
import os
os.makedirs(os.path.dirname(out), exist_ok=True)
prs.save(out)
print("saved:", out)
print("slides:", len(prs.slides.__iter__.__self__._sldIdLst))
