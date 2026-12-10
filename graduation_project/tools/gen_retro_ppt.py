# -*- coding: utf-8 -*-
"""生成《EFHI 项目全流程复盘 —— AI 对话式开发：从 15EG 到 11EG 的交付历程》"""
from pptx import Presentation
from pptx.util import Inches, Pt, Emu
from pptx.dml.color import RGBColor
from pptx.enum.text import PP_ALIGN

BG   = RGBColor(0x0E, 0x14, 0x1F)
FG   = RGBColor(0xE8, 0xEE, 0xF6)
ACC  = RGBColor(0x3D, 0xD6, 0x8C)
WARN = RGBColor(0xFF, 0xA5, 0x3D)
BLUE = RGBColor(0x5A, 0x9E, 0xF8)
DIM  = RGBColor(0x8A, 0x9B, 0xB2)
CARD = RGBColor(0x18, 0x22, 0x33)

prs = Presentation()
prs.slide_width, prs.slide_height = Inches(13.333), Inches(7.5)
BLANK = prs.slide_layouts[6]


def slide():
    s = prs.slides.add_slide(BLANK)
    bg = s.shapes.add_shape(1, 0, 0, prs.slide_width, prs.slide_height)
    bg.fill.solid(); bg.fill.fore_color.rgb = BG
    bg.line.fill.background(); bg.shadow.inherit = False
    return s


def txt(s, l, t, w, h, text, size=16, color=FG, bold=False,
        align=PP_ALIGN.LEFT, ls=1.3):
    tb = s.shapes.add_textbox(Inches(l), Inches(t), Inches(w), Inches(h))
    tf = tb.text_frame; tf.word_wrap = True
    tf.margin_left = tf.margin_right = tf.margin_top = tf.margin_bottom = 0
    for i, ln in enumerate(text.split("\n")):
        p = tf.paragraphs[0] if i == 0 else tf.add_paragraph()
        p.alignment = align; p.line_spacing = ls
        r = p.add_run(); r.text = ln
        r.font.size = Pt(size); r.font.color.rgb = color
        r.font.bold = bold; r.font.name = "微软雅黑"
    return tb


def head(s, title, sub="", tag=""):
    bar = s.shapes.add_shape(1, 0, 0, prs.slide_width, Inches(0.9))
    bar.fill.solid(); bar.fill.fore_color.rgb = CARD
    bar.line.fill.background(); bar.shadow.inherit = False
    a = s.shapes.add_shape(1, 0, 0, Inches(0.08), Inches(0.9))
    a.fill.solid(); a.fill.fore_color.rgb = ACC
    a.line.fill.background(); a.shadow.inherit = False
    txt(s, 0.45, 0.18, 9.5, 0.55, title, 25, FG, True)
    if sub:
        txt(s, 0.47, 1.02, 11.4, 0.4, sub, 12.5, DIM)
    if tag:
        b = s.shapes.add_shape(1, Inches(10.6), Inches(0.22), Inches(2.25), Inches(0.46))
        b.fill.solid(); b.fill.fore_color.rgb = BG
        b.line.color.rgb = ACC; b.line.width = Pt(1.2); b.shadow.inherit = False
        txt(s, 10.6, 0.3, 2.25, 0.3, tag, 12, ACC, True, PP_ALIGN.CENTER)


def card(s, l, t, w, h, title, body, col=ACC, tsize=15, bsize=12.5, ls=1.32):
    c = s.shapes.add_shape(1, Inches(l), Inches(t), Inches(w), Inches(h))
    c.fill.solid(); c.fill.fore_color.rgb = CARD
    c.line.color.rgb = col; c.line.width = Pt(1.5); c.shadow.inherit = False
    txt(s, l + 0.2, t + 0.16, w - 0.4, 0.4, title, tsize, col, True)
    txt(s, l + 0.2, t + 0.62, w - 0.4, h - 0.75, body, bsize, FG, ls=ls)


def grid(s, items, top=1.65, height=2.4, cols=3, gap=0.22, tsize=15, bsize=12.5, ls=1.32):
    cw = (12.4 - gap * (cols - 1)) / cols
    for i, (h, b, col) in enumerate(items):
        row, c = divmod(i, cols)
        card(s, 0.45 + c * (cw + gap), top + row * (height + 0.18),
             cw, height, h, b, col, tsize, bsize, ls)


def bullets(s, l, t, w, items, size=13.5, gap=0.9):
    y = t
    for h, b in items:
        txt(s, l, y, w, 0.35, h, size + 1, ACC, True)
        txt(s, l + 0.25, y + 0.32, w - 0.25, 0.7, b, size, FG)
        y += gap


def table(s, rows, top=1.6, rh=0.5, widths=(4.6, 3.6, 4.2)):
    for i, r in enumerate(rows):
        y = top + i * rh
        bg = CARD if i == 0 else (BG if i % 2 else CARD)
        b = s.shapes.add_shape(1, Inches(0.45), Inches(y), Inches(12.4), Inches(rh - 0.04))
        b.fill.solid(); b.fill.fore_color.rgb = bg
        b.line.fill.background(); b.shadow.inherit = False
        x = 0.62
        for j, cell in enumerate(r):
            col = DIM if i == 0 else (WARN if j == 1 else FG)
            if i > 0 and j == 2:
                col = ACC
            txt(s, x, y + 0.09, widths[j], 0.4, cell, 12, col, i == 0)
            x += widths[j]


# ============================================================ 1 封面
s = slide()
b = s.shapes.add_shape(1, 0, Inches(2.0), prs.slide_width, Inches(2.9))
b.fill.solid(); b.fill.fore_color.rgb = CARD
b.line.fill.background(); b.shadow.inherit = False
txt(s, 0.9, 2.3, 11.5, 0.7, "EFHI 项目全流程复盘", 42, ACC, True)
txt(s, 0.9, 3.15, 11.5, 0.5, "从 15EG 到 11EG：一次 AI 对话式开发的完整交付历程", 20, FG)
txt(s, 0.9, 3.85, 11.5, 0.4,
    "事件相机 HDR 预处理 IP · 6 个交付版本 · 3 类 Vivado 环境 · 仿真→上板→迭代", 13, DIM)
txt(s, 0.9, 6.35, 11.5, 0.4, "2026-10 ~ 2026-12   |   全流程 AI 对话驱动", 12, DIM)

# ============================================================ 2 全景
s = slide()
head(s, "全景：这次到底做了什么", "一条线看完 6 个交付版本")
grid(s, [
    ("产品", "APS + DVS 双模态采集\nFPGA 做预处理\nNPU 做 HDR 重建\n\n目标场景：逆光 / 强光 / 高速", ACC),
    ("芯片演进", "15EG (XCZU15EG)\nVivado 2022.2\n\n↓ 迁移\n\n11EG (XCZU11EG)\nVivado 2020.1", BLUE),
    ("交付产出", "6 个交付包 (1104→1125)\nbit + XSA + 文档\n\nLDR 0 差异\nDVS 0 差异\nPCIe Gen3 x4", ACC),
], top=1.6, height=2.5, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.35), Inches(12.4), Inches(2.3))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = WARN; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.55, 12.0, 0.4, "复盘的核心问题", 15, WARN, True)
txt(s, 0.7, 5.0, 11.9, 1.5,
    "① 15EG 上卡住的那个『数据对但状态不对』的问题，最后定位到谁？\n"
    "② 迁移到 11EG、Vivado 从 2022.2 降到 2020.1，额外付出了哪些代价？\n"
    "③ XDMA / DVS / LDR 三条主线各踩了哪些坑？\n"
    "④ 协作里哪些做得好、哪些做得差、根本原因是什么？\n"
    "⑤ 下次这类项目，流程该怎么改？",
    13, FG, ls=1.4)

# ============================================================ 3 产品链路
s = slide()
head(s, "背景：三条主线（XDMA / DVS / LDR）在同一条链路上",
     "EFHI04 = 事件相机 HDR 重建前端")
grid(s, [
    ("XDMA 主线", "PCIe 枚举、MSI 中断\nBAR0 配置面\nH2C / C2H 数据通道\n16 路 user IRQ\n\n11EG 实测：Gen3 x4", BLUE),
    ("DVS 主线", "事件流读入 → seek → 窗口切分\n→ 5 时间 bin 体素累积\n→ int8 量化\n\n难点：与 APS 帧【同一时基】", ACC),
    ("LDR 主线", "APS 帧 → ROI 裁剪 → 3×3 resize\n→ 800×600 BGR → int8\n\n难点：DataMover 命令【不跨 2KB/4KB】", ACC),
], top=1.6, height=2.45, cols=3)

txt(s, 0.6, 4.4, 12.2, 2.2,
    "三者最终汇合成 NPU 的两个输入张量：\n"
    "     LDR  : [N, 3, 600, 800]  int8，RGB/255，无 gamma\n"
    "     Event: [N, 5, 600, 800]  int8，整帧 absmax 归一化（保留正负极性）\n"
    "\n"
    "所以任何一条线的 bug 都会直接表现为「重建结果不对」，而 FPGA 侧无法区分是哪一条线的锅。\n"
    "⇒ 必须逐线做【逐字节 golden 比对】，而不是只看最终 PSNR。",
    13, FG, ls=1.45)

# ============================================================ 4 阶段一 15EG
s = slide()
head(s, "阶段一（15EG）：架构定型与仿真基线", "Vivado 2022.2 · XCZU15EG", "15EG")
bullets(s, 0.6, 1.7, 6.0, [
    ("架构一次定死：AXI + UI 双通路并存", "AXI 只服务 EV/APS 读与 OUT 写；UI（native）只服务 SC/SCAN/CLEAR\nnative 下 SC 绝不经过 AXI 主口（top:664 硬接 0）"),
    ("性能目标与基线", "目标 183 ms → 15 fps(66.7 ms)\nnative 上板基线 101.43 ms/窗\nPS 侧清零 scratch 19.2 MB 就要 72 ms（逐 uint32 写，267 MB/s）"),
], size=13, gap=1.15)

card(s, 6.85, 1.7, 6.0, 4.55, "这一阶段建立的【工程规范】（后来救了命）",
     "· 13 条『主管评审规范·不变式清单』\n"
     "· 读数【可信度分级】：哪些寄存器可信、哪些恒定无效\n"
     "   （0x120/124/128 三次上板一字不差 ⇒ 判为不可信）\n"
     "· 仿真必带官方 MIG 模型，14 轮全守恒\n"
     "· 『只写事实，疑似必须附证据路径』\n"
     "· 台账只追加、绝不修改历史节\n\n"
     "这些规范在 11EG 阶段直接复用了（比如 SELFTEST=0x5A5A0001 先验地址段）",
     ACC, 14, 12.5, 1.35)

# ============================================================ 5 15EG 卡住
s = slide()
head(s, "阶段一（15EG）：上板卡住 —— 数据全对，状态永不收工",
     "典型的『现象正确、根因隐蔽』", "15EG")
grid(s, [
    ("现象", "STATUS 恒 0x93\nT_DONE 到不了，BUSY 不退\n\n但数据是对的：\nACC=4400 / ABSMAX=5894\nERROR_CODE=0 / diff=0", WARN),
    ("量化缺口", "absmax_quant rd_cnt\n= 299,968 / 300,000\n\n正好少 32 拍\n= 恰好一笔 RB_REQ", WARN),
    ("仿真不复现", "含官方 MIG 的 14 轮仿真全部守恒\n\n只有 tb_ui_conc 加 +JAM\n才能复现『少 1 拍』\nASKED=SEEN=300000 但 SCAN_BEATS=299999", WARN),
], top=1.6, height=2.6, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.5), Inches(12.4), Inches(2.1))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.7, 12.0, 0.4, "定位方法（可复用的『二分归因』思想）", 15, ACC, True)
txt(s, 0.7, 5.15, 11.9, 1.3,
    "在 top 增加 ui_rd_ack 计数器（挂 0x150），上板比对命令数：\n"
    "   命令数 = 9,375 但 rd_cnt = 299,968 ⇒ 责任在 mig_ui_master（BL8 拆分 / 尾 burst）\n"
    "   命令数 = 9,374                                  ⇒ 责任在 u_mux_ui 的 scan 受理（req_wait_low / scan_acc_hit 契约）\n"
    "⇒ 不靠猜、不靠改 RTL 试错，而是【加一个计数器把责任二分】",
    12.5, FG, ls=1.38)

# ============================================================ 6 15EG 其它坑
s = slide()
head(s, "阶段一（15EG）：另外三个反复踩的坑", "都是『改了一处但不够』的典型", "15EG")
grid(s, [
    ("SC 多笔在飞改不动", "根因不在 axi_master_mux_multi，\n而在 accum_engine.sv：\nbusy_q 与 rmw_req 都等\nrmw_wr_done 才释放\n\n⇒ 必须三模块同改：\naccum_engine 多 outstanding\n+ top 多路 pending + per-entry 快照\n+ mux 加 scq(2~4深)+同址冲突检查\n\n只改 mux 或只改 top 都无效（各试过一次并回退）", WARN),
    ("resize 数组落成触发器", "6 个 resize 数组 + srcbuf_s\n本该是 BRAM，实测 295k FF\n\n告警 [Synth 8-4767]：\n数组是组合读 ⇒ BRAM 要求\n读数据寄存输出\n\n⇒ 给读路径加一级寄存输出，\n列循环用 1 深流水保持 1 列/拍\n（T_LDR 不变）", WARN),
    ("TB 内存布局重叠", "frame_w6 TIMEOUT 的真因\n不是逻辑，而是 TB 里\n全帧事件 0~10.5MB 撞 APS@8MB\n⇒ 事件索引 ≥524288 被覆盖\n⇒ seek 探测读垃圾 ⇒ done 过早\n\n⇒ TB 五段布局：\n事件@0 / APS@11MB / scratch@36,46\n/ 输出@56,58.5（共 60MB）", WARN),
], top=1.6, height=4.5, cols=3, tsize=14, bsize=11.5, ls=1.25)

# ============================================================ 7 迁移 11EG
s = slide()
head(s, "阶段二：迁移 11EG —— 降级 Vivado 版本带来的连锁代价",
     "Vivado 2022.2 → 2020.1 · XCZU15EG → XCZU11EG")
grid(s, [
    ("工程结构原罪", "BD 放在工程外\n(migrate_2020p1/)\nBD 内 gen_directory 是\n\"../../../../\" ⇒ 算到\nDVS_camera/（不存在）\n\n⇒ 打开就卡 90%", WARN),
    ("ILA 拖垮打开速度", "2 个 ILA xci 各 528 KB\nC_NUM_OF_PROBES=1\n却残留 PROBE1~1023\n共 3,069 项无效配置\n\n⇒ 清理后 139 KB", WARN),
    ("删 ILA 后 BD 闪退", "手工改 system.bd JSON：\n清了 components/nets/\ninterface_nets\n却漏了 design_tree\n里的节点索引\n\n⇒ 这才是闪退真因", WARN),
], top=1.6, height=2.55, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.5), Inches(12.4), Inches(2.1))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.7, 12.0, 0.4, "最终解法：不在原工程上修，而是从干净骨架重建", 15, ACC, True)
txt(s, 0.7, 5.15, 11.9, 1.3,
    "放弃 vivado_proj_2020c → 从 vivado_proj_2020b 骨架出发（BD 在工程内 / IP 在工程内 / 无相对路径）\n"
    "→ 用 python 精确生成 15 组件 BD：删 ILA×2 + probe_cat + probe_one，同时清 design_tree / nets / interface_nets\n"
    "→ 整套同步 18 个 RTL 文件（MD5 逐个核对）→ generate_target 只对顶层 system.bd → reset 全部 run\n"
    "⇒ 教训：环境损坏的恢复成本 ＞ 重建成本。出现 3 个以上叠加问题时，重建比修复快。",
    12.5, FG, ls=1.36)

# ============================================================ 8 XDMA 主线
s = slide()
head(s, "XDMA 主线：中断链路的三个坑", "这一条线单独能写一篇")
grid(s, [
    ("坑1：中断请求接了常量", "BD 里 xlconstant_1(CONST_VAL=0)\n→ xdma_0/usr_irq_req\nirq_bridge 的输出口悬空\n\n⇒ MSI 永远发不出去\n⇒ v2~v9 全部失败\n\n修复：\nirq_bridge_0/usr_irq_req\n→ xdma_0/usr_irq_req", WARN),
    ("坑2：ACK 跨域采不到", "XDMA usr_irq_ack 是 125 MHz\n单拍脉冲（8 ns）\nirq_bridge 在 100 MHz（周期 10 ns）\n\n⇒ 脉冲比采样周期还窄\n⇒ 实测连续 2 次 0 捕获\n\n三级同步只能消亚稳态，\n解决不了『采不到』", WARN),
    ("坑3：cfg_mgmt 被 tie0", "2020b 的 14 组件 BD 用\nxdma_tie0 把 cfg_mgmt 拉死\n⇒ EP 侧读不到链路状态\n\n⇒ 只能靠 RC 侧 lspci 判读\n（这是实测中绕了很久的点）", WARN),
], top=1.6, height=2.6, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.5), Inches(12.4), Inches(2.1))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.7, 12.0, 0.4, "最终中断状态：MSI 通了，ACK 靠超时兜底", 15, ACC, True)
txt(s, 0.7, 5.15, 11.9, 1.3,
    "实测：RC 侧 /dev/xdma0_events_0 读到 1（MSI 送达 2/2）；EP 侧 ACKCNT=0、TMOCNT=1（走了超时）\n"
    "⇒ 结论：MSI 不丢、req 靠超时撤销，但中断吞吐受限、ACK_CNT 读数偏小\n"
    "⇒ 处理：不藏着 —— 写进交付文档第 6 节『已知非故障』，并明确要求软件侧用 events_0 判中断次数\n"
    "⇒ 根治方案（未做，需改 BD）：给 irq_bridge 引入 125 MHz 时钟，在 125M 域把 ack 展宽到 ≥24 ns",
    12.5, FG, ls=1.36)

# ============================================================ 9 DVS 主线
s = slide()
head(s, "DVS 主线：事件通路的三个坑", "『时基对齐』是这个产品的技术命门")
grid(s, [
    ("坑1：时基对齐到 µs 级", "必须让 APS 曝光结束时刻\n与 DVS 事件窗口同一时基\n\n窗口定义：\n[center − T/2, center + T/2)\n\n验证：华科 frames.csv 4 帧\n(s+e)>>1 与 e−((span+1)>>1)\n逐 µs 等于相机 timestamp_us", ACC),
    ("坑2：seek 机制", "全帧事件 3.2 MB，需要\n按时间窗随机定位\n\nEVT_SEEK 默认关闭（opt-in）\n4K 窗下：\n开 seek → 0.44~0.79 M 拍\n关 seek → 1.32~1.62 M 拍\n\n⇒ 必须单独建 tb_evt_seek 单元", ACC),
    ("坑3：体素化口径", "事件按 5 个时间 bin 累积\n保留正负极性（增/减）\n整帧 absmax 归一化\n\n⇒ 网络才能读出\n亮度变化的趋势\n⇒ 与 APS 曝光严格对齐", ACC),
], top=1.6, height=2.6, cols=3)

txt(s, 0.6, 4.55, 12.2, 2.0,
    "为什么这条线最容易出错：\n"
    "     事件流没有『帧』的概念，只有连续的时间戳。任何一处时间口径不一致，\n"
    "     融合结果就会『看起来对、但全错』——而且不会报错，只会体现在 PSNR 上。\n"
    "\n"
    "     ⇒ 团队为此专门写了《窗口切分与定位方案》，把对齐规则逐 µs 验证并留档\n"
    "     ⇒ 这是本项目里【最有价值的工程资产】：不是代码，是口径定义。",
    13, FG, ls=1.42)

# ============================================================ 10 LDR 主线
s = slide()
head(s, "LDR 主线：两个坑，一个是逻辑，一个是流程", "最后定位真因的过程最典型")
grid(s, [
    ("坑1（流程）：改了 6 次都无效", "我改的：\nip_repo_2020/.../src/dm_cmd.sv\n（从未参与编译）\n\n工程实际编译的：\nbd/system/ipshared/edd0/src/\ndm_cmd.sv（9,765 B 旧版）\n\n6 次修改，LDR 错字节数\n一字不差：612,346", WARN),
    ("坑2（逻辑）：命令跨 4KB", "dm_cmd 拆 DataMover 命令时\n只限 ≤2048 B\n却没检查是否跨 2KB/4KB 边界\n\n修复：\nto_bnd = 2048 − cur_addr[10:0]\ncap 截到边界\n\n⇒ LDR 42.5% → 0 差异", ACC),
    ("附带优化：打拍与 BRAM", "absmax 入口打拍（含复位）\n仿真验证改前改后完全一致\n\nwq_a/wq_d 加 ram_style=block\n释放约 7,680 FF\n\n⇒ 但对拥塞无改善\n（起点 overlaps 仍 106,714）", BLUE),
], top=1.6, height=2.6, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.5), Inches(12.4), Inches(2.1))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = WARN; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.7, 12.0, 0.4, "这两条坑合起来说明了一件事", 15, WARN, True)
txt(s, 0.7, 5.15, 11.9, 1.3,
    "坑1 是【过程性错误】：改文件前没确认「工程实际编译的是哪一份」\n"
    "坑2 是【算法性错误】：命令边界没考虑下游 MIG/HP 通道的页约束\n"
    "\n"
    "⇒ 前者靠纪律（改前先查 OOC 日志里的 synthesizing module 路径），后者靠设计评审（对齐规则要写进规范）",
    12.5, FG, ls=1.38)

# ============================================================ 11 时序与拥塞
s = slide()
head(s, "时序与拥塞：两次错误推断 + 一行属性", "11EG 布线卡了 2.5 小时")
grid(s, [
    ("错误推断 1", "以为是 wq_d 的 7,680 FF\n造成拥塞\n→ 强制改 BRAM\n（RAMB18 +2，FF −7,600）\n\n⇒ overlaps 起点仍 106,714\n❌ 完全无效", WARN),
    ("错误推断 2", "以为是 set_clock_groups 缺失\n（hold −0.403 是 CDC 假违例）\n→ 查 v19 routed.dcp：\nhold 路径两端都在 clk_pl_0（同域）\n实际 hold 只有 −0.021 ns\n\n❌ 判断错误", WARN),
    ("正确定位", "report_high_fanout_nets 第一名：\nu_core/u_axi_mux/dp_reset_n\n（本文件 49 处使用）\n\nreport_design_analysis：\n热点 Flop 密度 68~72%\nLUTRAM/BRAM = 0%", ACC),
], top=1.6, height=2.55, cols=3)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.45), Inches(12.4), Inches(2.2))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(2); box.shadow.inherit = False
txt(s, 0.7, 4.65, 6.0, 0.4, "解法：1 行属性", 15, ACC, True)
txt(s, 0.7, 5.1, 6.0, 0.45, "(* max_fanout = 100 *) logic dp_reset_n;", 14.5, FG, True)
txt(s, 0.7, 5.65, 6.0, 0.6, "让综合器把复位复制成约百份，\n把单点连接摊开", 12, DIM)
txt(s, 7.0, 4.65, 5.7, 1.9,
    "效果：\n"
    "overlaps  106,714 → 0（完全收敛）\n"
    "WHS       −0.403 → +0.010（转正）\n"
    "布线耗时   2.5 小时未完成 → 40 分钟\n"
    "最终时序   WNS −0.013 / TNS −0.129",
    12.5, FG, ls=1.45)

# ============================================================ 12 交付
s = slide()
head(s, "交付：6 个版本，一份完整的交付包结构", "从 11-04 到 11-25")
table(s, [
    ("交付版本", "关键内容", "结论"),
    ("11-04 / 11-05", "11EG 工程首版，BD 建立", "中断请求接常量，MSI 不通"),
    ("11-13", "首次 XDMA 打通", "PCIe 枚举成功"),
    ("11-18 / 11-19", "v10：修 usr_irq_req + efhi irq 电平化", "MATCH ✅ 3/3 ✅（历史最佳）"),
    ("11-25（本次）", "dm_cmd 截断 + max_fanout + BRAM + ack 同步", "LDR/DVS 双 0 差异，PCIe x4"),
], top=1.65, rh=0.62)

grid(s, [
    ("交付包结构", "bit/ + SHA256\nxsa/（含 bit）\n上板脚本/\n测试数据/\nREADME + 测试流程\n+ 版本矩阵与已知风险", ACC),
    ("写给软件的三条硬信息", "① 已知非故障清单\n（ACK_CNT=0 不算坏）\n② 烧 bit 后 PCIe 需重枚举\n③ 时序余量仅 −13 ps 的标注", ACC),
    ("必须如实写的缺陷", "ACK 回传 0/2\n（8ns 脉冲跨 10ns 域）\n→ 写进文档第 6 节\n→ 给出根治方案与工作量", WARN),
], top=4.35, height=2.3, cols=3)

# ============================================================ 13 迭代方法论
s = slide()
head(s, "方法论：一次迭代的标准闭环", "15EG 阶段建立，11EG 阶段严格执行")
stages = [
    ("1 改一处", "一轮只改一个\n维度"),
    ("2 仿真回归", "含官方 MIG\n单元 + 矩阵"),
    ("3 构建", "全量重跑\nOOC + impl"),
    ("4 上板", "JTAG 烧写\n+ psu_init"),
    ("5 读数", "只信【可信度分级】\n里的寄存器"),
    ("6 归因", "加计数器二分\n不靠猜"),
    ("7 记录", "台账只追加\n写事实不写结论"),
]
n = len(stages); w = 12.4 / n
for i, (h, b) in enumerate(stages):
    left = 0.45 + i * w
    col = ACC if i in (0, 5, 6) else DIM
    sh = s.shapes.add_shape(1, Inches(left), Inches(2.0), Inches(w - 0.12), Inches(1.5))
    sh.fill.solid(); sh.fill.fore_color.rgb = CARD
    sh.line.color.rgb = col; sh.line.width = Pt(1.2); sh.shadow.inherit = False
    txt(s, left, 2.2, w - 0.12, 0.35, h, 13, col, True, PP_ALIGN.CENTER)
    txt(s, left + 0.1, 2.62, w - 0.32, 0.8, b, 11, FG, False, PP_ALIGN.CENTER)
    if i < n - 1:
        txt(s, left + w - 0.12, 2.55, 0.12, 0.3, "→", 13, DIM, True, PP_ALIGN.CENTER)

txt(s, 0.6, 4.0, 12.2, 2.6,
    "这个闭环里最值钱的两条纪律：\n"
    "\n"
    "① 读数可信度分级 —— 不是所有寄存器都能用。\n"
    "     0x120/124/128（ASKED/SEEN/SNAP）三次上板读数一字不差，被判为不可信并写进文档；\n"
    "     而 SELFTEST=0x5A5A0001 是先验门槛，不等则其余读数全部作废。\n"
    "     ⇒ 没有这条，会拿错误读数当证据，越查越偏。\n"
    "\n"
    "② 改完必须验证『生效』，而不是『命令执行成功』。\n"
    "     dm_cmd 改了 6 次，每次都『成功』，但改的不是被编译的文件。",
    13, FG, ls=1.42)

# ============================================================ 14 协作好的
s = slide()
head(s, "协作复盘（一）：做得好的 6 件事", "这些应当固化进团队规范")
bullets(s, 0.6, 1.7, 12.0, [
    ("① 建立了不依赖聊天记录的文档体系", "台账只追加不修改、读数可信度分级、13 条不变式清单、专门的口径文档（窗口切分方案）"),
    ("② 用『二分归因』代替『改 RTL 试错』", "加一个计数器就能把责任在 mig_ui_master 和 u_mux_ui 之间切开，不靠猜"),
    ("③ 缺陷如实写进交付文档", "ACK 回传 0/2 没藏，标注为『已知非故障』并给出根治方案与工作量，避免软件侧误判"),
    ("④ 建立了可复用的上板脚本体系", "烧写/门铃/LDR/DVS/中断/比对全部脚本化，跨板跨版本可复用"),
    ("⑤ 保留了三类备份，使错误可回滚", "BD 的 .bak、ip 目录的 .b14bak、RTL 的 .bak_prebram/.bak_prefanout"),
    ("⑥ 逐步把经验沉淀成规则文件", "AGENTS.md 的 R1~R6 红线条款（证据优先、先契约后代码、修改即回归）"),
], size=13.5, gap=0.85)

# ============================================================ 15 协作不好的
s = slide()
head(s, "协作复盘（二）：做得不好的 6 件事", "每一条都真实发生过")
rows = [
    ("改错文件却报告『已修复』", "6 次，每次都言之凿凿，字节数一字不差也没怀疑自己", "没有『验证生效』的强制动作"),
    ("破坏性操作让工程不可逆损坏", "删 cache / 改 BD 路径 / 删 ILA 又恢复，三者叠加后无法打开", "动手前没先复制备份"),
    ("基于路径名的过度推断", "从 3DGS 推断成『3D 高斯泼溅』，实际是事件相机 HDR 重建", "没先读 _npu/ 下的部署文档"),
    ("陷入『修 A 坏 B』的死循环", "2020c 坏了去修 2020b，2020b 好了又回头修 2020c", "没有止损判据与时间盒"),
    ("把『能跑』当『正确』", "综合通过、时序过了就报成功，直到被问『TNS 还有问题』", "没主动核对 TNS 与路径数"),
    ("重复犯同一类流程错误", "get_files *.bd 通配、run 状态未 reset、sftp.put 静默失效，各踩两次", "错误没有形成检查表"),
]
t = 1.65
for i, (a, b, c) in enumerate(rows):
    y = t + i * 0.92
    sh = s.shapes.add_shape(1, Inches(0.45), Inches(y), Inches(12.4), Inches(0.82))
    sh.fill.solid(); sh.fill.fore_color.rgb = CARD
    sh.line.fill.background(); sh.shadow.inherit = False
    d = s.shapes.add_shape(9, Inches(0.62), Inches(y + 0.22), Inches(0.38), Inches(0.38))
    d.fill.solid(); d.fill.fore_color.rgb = WARN
    d.line.fill.background(); d.shadow.inherit = False
    txt(s, 0.62, y + 0.26, 0.38, 0.3, str(i + 1), 11, BG, True, PP_ALIGN.CENTER)
    txt(s, 1.15, y + 0.1, 3.5, 0.4, a, 12.5, WARN, True)
    txt(s, 4.8, y + 0.12, 4.6, 0.6, b, 11.5, FG)
    txt(s, 9.55, y + 0.14, 3.3, 0.55, "根因：" + c, 11, DIM)

# ============================================================ 16 为什么
s = slide()
head(s, "根因分析：为什么会出现这些错误", "把现象归到 4 个类别")
grid(s, [
    ("A 类：缺少事实核对", "改前没确认编译路径\n推断前没读部署文档\n恢复后没核对资源数字\n\n⇒ 对策：改前/改后各要一个\n『可验证锚点』", WARN),
    ("B 类：缺少破坏性防护", "删 cache、改 BD 路径、改 JSON\n全都没有前置备份\n\n⇒ 对策：一切破坏性操作前\n先复制；改 JSON 前后各存一份", WARN),
    ("C 类：缺少止损机制", "修工程无时间盒、无判据\n一个方向失败不换思路\n\n⇒ 对策：连续 2 轮无进展\n就停下来重新评估方向", WARN),
    ("D 类：缺少证据留存", "关键事实只在聊天记录里\n上下文一压缩就丢失\n（本次连 RC 的 IP 都想不起来）\n\n⇒ 对策：外部信息（IP/账号/\n场景背景）必须落文档", BLUE),
], top=1.65, height=2.55, cols=4)

box = s.shapes.add_shape(1, Inches(0.45), Inches(4.45), Inches(12.4), Inches(2.2))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = ACC; box.line.width = Pt(1.5); box.shadow.inherit = False
txt(s, 0.7, 4.65, 12.0, 0.4, "最核心的一条", 15, ACC, True)
txt(s, 0.7, 5.1, 11.9, 1.4,
    "A/B/C/D 四类的共同解法只有一个：【先落文档，再动手】\n"
    "\n"
    "   15EG 阶段之所以能收敛，靠的正是台账 + 不变式清单 + 口径文档；\n"
    "   11EG 阶段之所以绕远路，是因为一开始没有把『2020c 的工程结构为什么坏』写成结论文档。\n"
    "\n"
    "   ⇒ AI 不会自动记住跨会话的外部事实，但文档会。",
    13, FG, ls=1.42)

# ============================================================ 17 未来流程
s = slide()
head(s, "未来这类项目应该怎么做：8 步流程 + 3 条铁律",
     "把这次的教训变成流程")
steps = [
    ("0 立项", "写一页纸：产品是什么\n数据流是什么\n判据是什么"),
    ("1 架构契约", "先写不变式清单\n（通路归属/接口/对齐规则）"),
    ("2 单一基线", "只维护一个工程\nIP 全部在工程内\n禁止相对路径"),
    ("3 黄金链路", "先让一条最小通路\n端到端跑通并出 golden"),
    ("4 逐线扩展", "XDMA → DVS → LDR\n一条一条做，逐字节比对"),
    ("5 迭代闭环", "改一处→仿真→构建→\n上板→读数→归因→记录"),
    ("6 收敛", "先功能后时序；\n拥塞先查高扇出"),
    ("7 交付", "bit+XSA+文档+\n已知非故障清单"),
]
n = len(steps); w = 12.4 / n
for i, (h, b) in enumerate(steps):
    left = 0.45 + i * w
    col = ACC if i in (0, 1, 3, 7) else DIM
    sh = s.shapes.add_shape(1, Inches(left), Inches(1.7), Inches(w - 0.1), Inches(1.85))
    sh.fill.solid(); sh.fill.fore_color.rgb = CARD
    sh.line.color.rgb = col; sh.line.width = Pt(1.2); sh.shadow.inherit = False
    txt(s, left, 1.9, w - 0.1, 0.35, h, 12.5, col, True, PP_ALIGN.CENTER)
    txt(s, left + 0.08, 2.3, w - 0.26, 1.1, b, 10, FG, False, PP_ALIGN.CENTER)

box = s.shapes.add_shape(1, Inches(0.45), Inches(3.85), Inches(12.4), Inches(3.0))
box.fill.solid(); box.fill.fore_color.rgb = CARD
box.line.color.rgb = WARN; box.line.width = Pt(2); box.shadow.inherit = False
txt(s, 0.75, 4.05, 12.0, 0.45, "三条铁律（本次用真金白银换来的）", 16, WARN, True)
txt(s, 0.75, 4.6, 11.9, 2.1,
    "① 改文件前，先用 OOC 日志确认『工程实际编译的是哪一份』\n"
    "     —— 这一条能省掉 6 次无效修复和大约半天时间\n"
    "\n"
    "② 一切破坏性操作前先复制备份；改 JSON 前后各留一份\n"
    "     —— 这一条能省掉『工程彻底打不开』后的一整轮重建\n"
    "\n"
    "③ 任何『已完成』都必须附一个可验证锚点：日志行号 / 报告数字 / 寄存器读数 / 文件哈希\n"
    "     —— 这一条能同时防住『改错文件』『把能跑当正确』两类错误",
    13, FG, ls=1.5)

# ============================================================ 18 指标总表
s = slide()
head(s, "关键指标总表", "全部来自实测日志")
table(s, [
    ("指标", "开始", "最终"),
    ("LDR 字节差异（stride=3840）", "612,346 / 1,440,000（42.5%）", "0 / 1,440,000"),
    ("DVS 字节差异", "未测通", "0 / 2,400,000"),
    ("布线 overlaps 起点", "106,714", "106,714 → 最终 0"),
    ("WNS / TNS", "−8.398 / 走不完", "−0.013 / −0.129"),
    ("WHS / THS", "−0.403 / −206", "+0.010 / 0.000"),
    ("15EG 上板基线 → 目标", "183 ms → 66.7 ms(15fps)", "native 101.43 ms/窗"),
    ("bitstream", "RTSTAT-6 失败", "completed successfully"),
    ("PCIe / MSI", "未验证", "Gen3 x4 / 送达 2/2"),
], top=1.6, rh=0.55)

txt(s, 0.6, 6.75, 12.2, 0.5,
    "注：15EG 段的 183→101.43 ms 来自 PS 侧清零与 UI 通路改造；本次 11EG 未重跑计时程序（性能应保持一致，但未实测）。",
    11.5, DIM)

# ============================================================ 19 结尾
s = slide()
txt(s, 0.9, 2.3, 11.5, 0.8, "结论", 40, ACC, True, PP_ALIGN.CENTER)
txt(s, 0.9, 3.3, 11.5, 2.6,
    "AI 对话式开发真正的价值，不是「写代码快」，\n"
    "而是「能在海量证据里持续追踪一条因果链」。\n"
    "\n"
    "但它同样会把错误放大得很快 ——\n"
    "所以「先落文档，再动手」和「改完必须验证生效」\n"
    "这两条，不是流程优化，而是能不能用 AI 做硬件开发的【准入条件】。",
    17, FG, False, PP_ALIGN.CENTER, 1.5)
txt(s, 0.9, 6.3, 11.5, 0.4,
    "交付物：fpga_11eg/deliver_11eg_20261125/   |   生成脚本：tools/gen_ai_dev_ppt.py",
    12, DIM, False, PP_ALIGN.CENTER)

out = r"d:/1.Project/3DGS/DVS_camera/efhi_opt_ai/docs/EFHI项目全流程复盘_15EG到11EG.pptx"
prs.save(out)
print("saved:", out, "| slides:", len(prs.slides._sldIdLst))
