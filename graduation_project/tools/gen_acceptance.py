# -*- coding: utf-8 -*-
"""生成「验收签核表」HTML —— tools/gen_acceptance.py → artifacts/acceptance.html

页面结构：
  ① 模块关系图（手绘 SVG）：模块 + 连线（数据流 / 配置广播）+ 每个模块的 输入 / 输出 需求
  ② 总体：功能 / 验证方法（分层）/ 签核判据（A1–A8）+ ERROR_CODE 语义与实测
  ③ 逐模块签核表：功能 / 输入 / 输出 / 验证测试方法 / 签核标准 / 状态
  ④ 未签核与待办

证据来源：docs/验证与验收判据.md、docs/接口与寄存器定义.md、docs/多未完成队列设计.md、
          msim/sim_*.log（逐字节 + 协议 + 性能打点）、synth/*.rpt（时序与资源）。
"""
import os
import sys

try:
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
except Exception:
    pass

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "artifacts", "acceptance.html")

# ============================================================ ① 关系图（SVG）

# 模块盒：(x, y, w, h, 类别, 标题, [正文行...])
CLS_COLOR = {"ctrl": "#d29922", "evt": "#8957e5", "out": "#2ea043", "bus": "#1f6feb", "ext": "#8b949e"}
BOXES = [
    (40, 20, 200, 78, "ext", "PS / 驱动", ["AXI4-Lite 主 · 写配置 + START", "回读 STATUS/ERROR_CODE · irq"]),
    (960, 20, 240, 78, "ext", "DDR（AXI4 从）", ["EVT_ADDR · SCRATCH_A/B", "EVENT_OUT · LDR_OUT · APS_ADDR"]),
    (88, 170, 248, 80, "ctrl", "ctrl_regs_axi_lite", ["入: PS 写/回读（AXI4-Lite）", "出: 配置广播 12 组 · 回读 · irq"]),
    (88, 296, 248, 80, "evt", "evt_reader", ["入: 配置 + 事件段读数据", "出: 过滤记录流 ev_* · ACCEPTED"]),
    (88, 422, 248, 80, "evt", "q12_weight", ["入: 记录流（t/dt）+ T 系数", "出: bin_L/R · w_L/w_R（≡4096）"]),
    (88, 548, 248, 80, "evt", "accum_engine ×4", ["入: 权重/极性 · RMW 读回值", "出: int32 饱和写回 · sat · done"]),
    (712, 296, 248, 80, "out", "absmax_quant", ["入: scratch 扫描读 ×2 遍", "出: absmax · int8 写 2.4 MB"]),
    (712, 548, 248, 80, "out", "ldr_path", ["入: APS 4K 整行读（11520 B/行）", "出: 3×3 平均 + ROI → 1.44 MB"]),
    (400, 360, 248, 200, "bus", "axi_master_mux_multi", [
        "入: 四类请求汇聚", "     SC ＞ 事件 ＞ 扫描 ＞ 输出",
        "出: AXI4 主口 AR/R/AW/W/B", "· 读写双状态机 · 单口复用", "· 不跨 4KB · INCR", "· WSTRB 字节通道对齐"]),
    (712, 296, 0, 0, "", "", []),  # 占位（下方 quant_core 标注用，不渲染）
]

# 连线：(路径 d, 样式类, 箭头, 角标号或 None, 标签, 标签 x, 标签 y, 锚点)
EDGES = [
    # PS ↔ ctrl_regs（双向）
    ("M140,98 L140,168", "edge", "both", None, "AXI4-Lite：配置 + 回读 + irq", 152, 114, "start"),
    # 事件链
    ("M212,376 L212,420", "edge", "end", None, "记录流 ev_*", 222, 404, "start"),
    ("M212,502 L212,546", "edge", "end", None, "权重 + bin", 222, 530, "start"),
    # 四类请求 → mux
    ("M336,336 L368,336 L368,380 L398,380", "edge", "end", "1", "", 0, 0, "start"),
    ("M336,588 L368,588 L368,530 L398,530", "edge", "end", "2", "", 0, 0, "start"),
    ("M712,336 L680,336 L680,380 L650,380", "edge", "end", "3", "", 0, 0, "start"),
    ("M712,588 L680,588 L680,530 L650,530", "edge", "end", "4", "", 0, 0, "start"),
    # mux → DDR
    ("M524,360 L524,80 L958,80", "edge", "end", "5", "AXI4 主口 AR/R + AW/W/B", 716, 73, "start"),
    # 配置广播（虚线）
    ("M88,210 L64,210 L64,588", "edgecfg", "none", "6", "", 0, 0, "start"),
    ("M64,336 L86,336", "edgecfg", "end", None, "", 0, 0, "start"),
    ("M64,462 L86,462", "edgecfg", "end", None, "", 0, 0, "start"),
    ("M64,588 L86,588", "edgecfg", "end", None, "", 0, 0, "start"),
    ("M336,200 L664,200 L664,572", "edgecfg", "none", None, "", 0, 0, "start"),
    ("M664,316 L710,316", "edgecfg", "end", None, "", 0, 0, "start"),
    ("M664,440 L650,440", "edgecfg", "end", None, "", 0, 0, "start"),
    ("M664,572 L710,572", "edgecfg", "end", None, "", 0, 0, "start"),
]

BOUNDARY = "efhi_preprocess_top —— 阶段调度 tstate：EVT → SCANQUANT → LDR → DRAIN → DONE ｜ ping-pong 双面 ｜ 看门狗 ｜ ERROR_CODE 汇总 → irq"

LEGEND = [
    ("1", "evt_reader → mux：事件段读（256-bit 突发 AR/R）"),
    ("2", "accum_engine → mux：SC 节点读-改-写（最高优先 · 2-beat 合并）"),
    ("3", "absmax_quant → mux：scratch 两遍扫描读 + int8 输出写"),
    ("4", "ldr_path → mux：APS 4K 整行读（11520 B/行）+ uint8 行写（75 beat/行）"),
    ("5", "mux → DDR：唯一 AXI4 主口（AR/R + AW/W/B；单口复用、按优先级仲裁）"),
    ("6", "虚线：ctrl_regs → 各模块「配置广播」（时间窗 / 几何 / 地址 / 运行参数，只读）"),
]

# ============================================================ ② 总体

OVERALL_FUNC = [
    "一窗（T = 10 ms，可配 5 ms；窗终点 WINDOW_END = t_end，t0 = t_end − T 由 IP 自算）内：读事件流（真实数据 ≈97 k 条/窗）→ Q12 权重 → scratch int32 体素累加（ping-pong 双面）",
    "两遍扫描 scratch：求全局 absmax → int8 量化 → 写 EVENT_OUT（600×800×5，2.4 MB）",
    "APS 4K 整行读（3840×2160 BGR888 = 24.88 MB，stride 11520）→ 片内 3×3 面积平均 resize（FLAGS[2] = RESIZE3X3）→ ROI 裁剪 + BGR↔RGB → 写 LDR_OUT（600×800×3，1.44 MB）；两路成对就绪 → PAIR_READY + irq",
]

# 验证分层：(层, 手段（脚本 / TB）, 覆盖, 实测结论)
VERIFY_LAYERS = [
    ("L1 模型级", "model/preprocess_ref.py · gen_golden.py --check-demo", "权重 / 累加 / absmax / 舍入口径",
     "差异 0 PASS（absmax=10234 与既有 golden 一致）"),
    ("L1b 边界回归", "model/regression.py（8 项）· window_slicer.py --selftest", "空窗 / 单事件 / u 整数 / 饱和 / 双舍入 / 切窗不拆 / 乱序防呆",
     "8/8 PASS；切窗与乱序全 PASS"),
    ("L2 算术核位级", "rtl/tb/tb_arith_core.sv + rtl/sim/run_arith_sim.ps1（iverilog）", "q12_weight · quant_core · sat_add32 位级向量",
     "fails=0（2,014 + 6,024 + 2,007 条）"),
    ("L3 端到端", "tb_efhi_preprocess.sv（msim：DDR 模型 + golden 逐字节）· 一键回归 msim/run_sim.bat", "全链路 + 错误码 + 性能打点",
     "三处输出（voxel_q12 / event_int8 / ldr_u8）逐字节 PASS；ERROR_CODE=0；ACCEPTED 与各窗 golden 逐一对账（真实窗 27,053~48,562）"),
    ("L4 真实数据（v2 · 4K）", "data/frame/ 与 data/frame1/ 的 dvs_events.bin + aps_frame.raw（4K）→ out_golden_real 6 窗（+define+TB_APS4K）· tools/run_real_suite_4k_all.py", "6 窗：事件窗过滤 + 4K APS + 片内 3×3 resize + 三处输出",
     "6 窗逐字节 0 差异；整窗 23.12~26.60 ms；ERROR_CODE=0；PC-ERR=0"),
    ("L5 协议", "axi_protocol_checker_lite（被动，全量）· tb_efhi_vipslv / axi_ram（小规模）", "VALID 稳定 / 握手 / 不跨 4KB / WSTRB",
     "CLEAN（0 violations）×全部回归；VIP 线复跑受 xsim 内存限制（待复跑）"),
    ("L6 综合与性能", "synth/*.rpt（Vivado）· msim [perf] 打点 · 波形 wave_perf.do / wave_perf_0.wlf", "时序 / 资源 / 带宽 / 墙钟 / 写侧节奏",
     "WNS **+0.825 ns** / 0 失败端点（OOC；完整工程布线后 **+0.550 ns / WHS +0.013 ns，0 失败端点**）；LUT **30,667（8.99%）** · FF **25,831（3.78%）** · **Block RAM 36/744**（ldr 行缓冲全进 BRAM）· DSP 90（工程内 LUT 31,468）；整窗 23.1~26.6 ms < 66.7 ms（余量 ≥2.5×）；APS 4K 整行 11520 B/行（360 beat）"),
]

# 签核判据：(判据, 通过标准, 实测结论)
CRITERIA = [
    ("A1 event 输出", "与 golden 逐字节一致（0 / 2,400,000）", "✅ PASS"),
    ("A2 LDR 输出", "与 golden 逐字节一致（0 / 1,440,000 × 6 窗；含 4K→720P 3×3 面积平均）", "✅ PASS"),
    ("A3 中间级", "Q12 体素与参考一致；ABSMAX 与参考一致", "✅ PASS（voxel 逐字节 + absmax 对账）"),
    ("A4 舍入开关", "FLAGS.bit3=0 / =1 分别与参考对应模式一致", "✅ PASS（tie_even / legacy 双模式回归）"),
    ("A5 边界用例", "空窗 / 单事件 / u 恰整数 / u→4 / 同址饱和", "✅ PASS（regression 8/8）"),
    ("A6 窗口切分", "同一 µs 事件整簇归属同一窗（不拆开）", "✅ PASS（window_slicer selftest）"),
    ("A7 错误上报", "任何异常显式置 ERROR_CODE（0 / 1–6 / 9），绝不静默",
     "✅ 实测：0（82 次正常）· 3（协议用例）· 9（看门狗 +WD_CYCLES=200000）；1/2/4/5/6 由 RTL 汇编通路覆盖"),
    ("A8 实时性", "单窗墙钟 ≤ 66.7 ms（v2：15 fps，T = 10 ms 窗）", "✅ 23.1~26.6 ms（真实数据 6 窗，余量 ≥2.5×）"),
]

ERR_CODES = [
    ("0", "无错误", "82 次回归实测 = 0"),
    ("1", "AXI 总线错误（SLVERR/DECERR）", "RTL 汇编通路（axi_err_code）"),
    ("2", "int32 累加溢出饱和", "RTL 汇编通路（acc_sat | quant_clip）"),
    ("3", "事件记录协议错误（长度/越界）", "实测（sim_p3 / sim_p4）"),
    ("4", "时间戳单调性破坏（防呆）", "RTL 汇编通路（order_err）"),
    ("5", "配置错误（WINDOW_US 等非法）", "RTL 汇编通路（cfg_err）"),
    ("6", "LDR 通路错误（地址/几何）", "RTL 汇编通路（ldr 侧）"),
    ("9", "看门狗超时", "实测（sim_wd6 / sim_wdf，+WD_CYCLES=200000）"),
]

# ============================================================ ③ 逐模块签核表

# (模块, 功能, 输入, 输出, 验证测试方法, 签核标准, 状态)
MODULE_TABLE = [
    ("efhi_preprocess_top", "阶段调度 + ping-pong + 看门狗 + 错误码汇总",
     "配置（ctrl_regs）；子模块 busy/done/stat", "阶段控制；PAIR_READY + irq；STATUS/ERROR_CODE",
     "端到端 TB（IRQ 等待 + 超时保护；探针 tstate/pingpong/scratch_cur 波形核对）",
     "一窗全流程跑完、三处输出逐字节 PASS；ERROR_CODE=0", "✅"),
    ("ctrl_regs_axi_lite", "AXI4-Lite 寄存器组：写入 + 回读 + WINDOW_US 合法性校验",
     "PS 写/读事务", "配置广播 12 组；状态回读；irq；cfg_err",
     "端到端 TB 逐笔写寄存器 + 回读比对；协议检查器（Lite 从口）",
     "写入即生效、回读一致；非法 WINDOW_US → cfg_err（ERROR_CODE=5）", "✅"),
    ("evt_reader", "事件段读 256-bit 突发 + 16B 记录解析 + 时间窗/ROI 过滤",
     "EVT_ADDR / REC_COUNT / WINDOW_END+T / ROI；DDR 读数据", "记录流 ev_*；ACCEPTED / DROPPED 计数",
     "端到端（accepted 与各窗 golden 对账）；VIP/检查器读协议",
     "ACCEPTED 与 golden 逐窗一致（真实窗 27,053~48,562）；voxel_q12 逐字节 0 差异", "✅"),
    ("q12_weight", "dt → 相邻两 bin Q12 权重（w_L + w_R ≡ 4096）",
     "记录流（t/dt）；T 系数", "bin_L/R、w_L/w_R、lane_valid",
     "算术核位级 2,014 条（tb_arith_core + iverilog，期望值来自 Python 参考模型）",
     "fails=0；w_L + w_R ≡ 4096；voxel 逐字节", "✅"),
    ("accum_engine ×4", "单区带累加：节点 RMW + int32 饱和加法 + 同址保序",
     "权重/极性；RMW 读回节点值；sc_done", "饱和值写回；sat 标志；sc_busy / sc_done",
     "算术核 sat_add32 2,007 条；端到端（含同址高密度饱和用例）",
     "fails=0；饱和 → ERROR_CODE=2；voxel 逐字节", "✅"),
    ("quant_core", "单元素量化 127·V/M（tie_even / legacy 双模式）+ clip",
     "V（Q12 int32）；M（全局 absmax）；模式位", "q（int8）",
     "算术核 6,024 条（双模式 × 边界 + 随机）；真实数据 6 窗",
     "fails=0；legacy 模式与交付方 golden 逐字节", "✅"),
    ("absmax_quant", "两遍扫描（求全局 absmax → 8-lane 量化打包 32B beat 写）",
     "scratch 扫描读 ×2 遍；模式位", "absmax 上报；EVENT_OUT 2.4 MB 写",
     "端到端（event_int8 逐字节）；真实数据 6 窗（4K APS 同窗）",
     "ABSMAX 对账一致；event_int8 6 窗 0 差异", "✅"),
    ("ldr_path", "APS 4K 整行读 → 3×3 面积平均 resize → ROI 裁剪 → BGR↔RGB → beat 打包",
     "APS 4K 行读（stride 11520）；ROI / input_bgr / RESIZE3X3 配置", "LDR_OUT 1.44 MB 写（75 beat/行）",
     "端到端（ldr_u8 逐字节 × 6 窗，与 aps_frame_resized.raw 的 ROI 对账）；单元测试 tb_ldr_resize 9/9 PASS",
     "6 窗逐字节 0 差异；resize 全域 100.0000% 吻合；关闭时与旧路径逐字节一致", "✅"),
    ("axi_master_mux_multi", "读写双状态机 + 四类访问仲裁（SC ＞ 事件 ＞ 扫描 ＞ 输出）",
     "四类请求；DDR 读数据 / B 响应", "AXI4 主口 AR/R/AW/W/B",
     "轻量协议检查器（全量回归）；Xilinx VIP / 第三方 axi_ram（小规模）",
     "0 violations；不跨 4KB；WSTRB 字节通道对齐", "✅ ⚠"),
]

UNSIGNED = [
    ("功能缺口", "无（v2 已收尾：SKEW_US 于 2026-10-16 **删除** ✓；三通路 + 4K resize 均逐字节 PASS ✓）"),
    ("✅ 10-19 已闭环（量化精度）", "int8 量化改为**精确实现**：K = floor(2^38/M) 倒数乘法 + **一次余数校正**（3 拍流水），对任意 M、V 与精确除法逐位一致。旧 `SYNTH_KQ_ONLY` 路径（K=2^32/M 不校正）在真实 4K 窗（M≈4.5e7，K 仅 95）每 2.4 M 元素差 1~4 字节（±1 LSB），且 legacy 分支用算术右移导致负值系统性差 1。验证：`tools/check_kq_equiv.py` 穷举（真实 6 窗 absmax + 边界 M）**0 差异**、`tb_arith_core` **0 fails**、A/B/C/D 四档**逐字节全绿且拍数不变**；完整工程布线后 **WNS +0.550 ns / WHS +0.013 ns / 0 失败端点**（LUT 31,468 = 9.22%）"),
    ("✅ 10-17 已闭环（资源）", "ldr 行缓冲「落成触发器」根治（A14）：根因 = 数组写在**异步复位** always_ff 内（日志唯一原因 `RAM is sensitive to asynchronous reset signal`，即使复位分支不给数组赋值）+ 读数未寄存。修法 = 读写搬进无复位 always_ff + 读路径加一级寄存输出并**预取 1 拍**（1 列/拍、1 beat/2 拍与逐字节结果不变）。实测 100 MHz：LUT 135,308→**27,030（7.92%）**、FF 351,873→**24,220（3.55%）**、Block RAM 0→**36/744**、WNS **+0.825 ns**/0 失败端点；A/B/C/D 全绿且拍数逐位相同（BRAM 36 高于原估 9~12 的原因见 docs/资源评估与ldr缓冲修复.md §8）"),
    ("✅ 10-16 v2 闭环（当前口径）", "口径升 v2：帧率 30 → **15 fps（预算 33.3 → 66.7 ms）**；APS **1280×720 → 4K 3840×2160（24.88 MB）**，**4K→720P 3×3 面积平均 resize 由 FPGA 做**（`ldr_path`，`FLAGS[2] = RESIZE3X3`，`out = (Σ9+4)*1821 >> 14`）；窗语义改 **`WINDOW_END` = t_end**（`t0 = t_end − T` 由 IP 自算）；`SKEW_US` 删除。真实 6 窗（`frame`/`frame1` × w0/w1/w6，`+define+TB_APS4K`）三处输出逐字节 PASS，整窗 **23.12~26.60 ms**，对 66.7 ms 余量 ≥2.5×"),
    ("✅ 10-14 已闭环", "中止后 abort_pending 未清 —— 由新增的「带在途事务中止」用例实测发现并已修复：根因是 abort_fire 为组合脉冲、被 dp_reset_n 异步复位在同一时间步内自毁，时钟域寄存器采不到清除沿 → 下一窗收尾 T_DRAIN 被误判为中止（无 irq/无 PAIR_READY）。修法：状态机改同步清零（数据通路仍走 dp_reset_n 异步复位）。复跑证据：abort_test.do 两例全绿（EVT 段 ABORT / LDR 段 SOFT_RESET：排空检查 PASS、STATUS=0、清零 scratch 重跑后三处逐字节 PASS + CLEAN）；全量回归相位拍数与修复前逐位相同（720P 口径：evt=1,669,744 / scan=1,059,380 / ldr=392,101）；真实数据 5 帧逐字节 PASS"),
    ("✅ 10-14 已闭环", "排空中止用例已补且全绿：msim/abort_test.do 两例（EVT 段 ABORT @5000 us / LDR 段 SOFT_RESET @30000 us）+ TB 的 +ABORT_US/+ABORT_MODE/+ABORT_RESTART；两例均『在途归零检查 PASS → 回 IDLE → STATUS=0 → 清零 scratch 重跑 → done irq + 三处逐字节 PASS + CLEAN』；另新增 real_quant_test.do（真实数据 5 帧 0 差异）"),
    ("覆盖扩展（可选）", "中止用例尚有 4 个未覆盖时刻：① SCAN 段中止（16.7–27.3 ms）② START 后极早中止（约 100 拍内）③ 连续两次中止 ④ 看门狗超时 × 在途事务的组合；需要加固时用 plusarg 组合即可（脚本已参数化）"),
    ("✅ 10-14 已闭环（性能）", "写通道 multi-outstanding 已实施：mux 写上下文 FIFO（深度 16，面向真实 DDR 的 B≈20~40 拍延迟）+ 发放/回收拆分；ldr_path 写侧改 gnt 推进 + 收尾排空；outstanding_cnt 计入 FIFO（drain 判据）。实测 LDR 相位 392,101→255,903 拍、整窗 31.21→29.85 ms（720P 口径；v2 4K 口径整窗 23.1~26.6 ms / 预算 66.7 ms）、LDR 带宽 1.12→1.72 GB/s；回归全绿（全量 + 中止两例 + 真实 5 帧 + LDR 5 帧）。过程中修复两个真 bug：sc_wr_pending 误清竞态（会死锁）、FIFO 指针越界（少回一次 sc_done）"),
    ("可选优化", "写发放仍为 AW→W 两拍串行（~3 拍/burst）：AW/W 同拍可再降 LDR ~1.4 ms；输出 beat 聚 32B→256B 可再降笔数（见 docs/写通道多未完成改造方案.md §7.5）"),
    ("待实现", "阶段重叠（SCANQUANT(n-1) ∥ EVT(n)、LDR ∥ EVT）：RTL 注释已列；需先解耦 LDR 通路并保持「成对就绪」栅栏"),
    ("口径修正", "带宽打点为标称值：scanBW 按单份 9.6 MiB 计（实际两遍读 ≈19.2 MiB → ≈2.0 GB/s）；ldrBW 按整帧计（实际整行读 2.30 MB → ≈0.95 GB/s）"),
    ("复核项", "时序余量（综合后）**+0.825 ns** / 0 失败端点 → 仍待 place & route 后确认；wstrb[2:3] 待确认"),
    ("复核项", "Xilinx VIP / axi_ram 协议线：近期复跑受 xsim 内存限制中断 → 待复跑（轻量检查器已全量 CLEAN）"),
]

# ============================================================ 渲染

CSS = """*{box-sizing:border-box}body{margin:0;padding:26px 30px 60px;background:#0f1419;color:#e6edf3;
font:14px/1.62 -apple-system,"Segoe UI","Microsoft YaHei",sans-serif;max-width:1320px}
h1{font-size:22px;margin:0 0 6px}h1 small{font-weight:400;color:#8b949e;font-size:13px;margin-left:8px}
h2{font-size:16px;margin:30px 0 10px;padding-left:9px;border-left:3px solid #1f6feb}
.note{color:#8b949e;font-size:12.5px;margin:0 0 14px}
.note code,.cell code{background:#0d1117;padding:1px 5px;border-radius:4px;font-size:11.5px;color:#7ee787}
.diagram{background:#161b22;border:1px solid #30363d;border-radius:12px;padding:10px 6px 2px;overflow-x:auto}
svg{display:block;width:100%;min-width:1100px;height:auto}
.bx{fill:#161b22;stroke:#30363d;stroke-width:1.2;rx:9}
.bnd{fill:none;stroke:#30363d;stroke-width:1.2;stroke-dasharray:7 5;rx:12}
.ttl{fill:#e6edf3;font:600 13px ui-monospace,Consolas,monospace}
.bttl{fill:#8b949e;font:12.5px -apple-system,"Segoe UI","Microsoft YaHei",sans-serif}
.sub{fill:#8b949e;font:10.6px ui-monospace,Consolas,monospace}
.bhdr{fill:#8b949e;font:11px ui-monospace,Consolas,monospace}
.edge{fill:none;stroke:#58a6ff;stroke-width:1.5}
.edgecfg{fill:none;stroke:#8b949e;stroke-width:1.2;stroke-dasharray:5 4}
.lbl{fill:#7ee787;font:10.5px ui-monospace,Consolas,monospace}
.bdg{fill:#1f6feb}
.bt{fill:#fff;font:600 10px -apple-system,"Segoe UI",sans-serif;text-anchor:middle}
.legend{color:#8b949e;font-size:12px;margin:10px 0 0;line-height:1.9}
.legend b{display:inline-block;min-width:20px;height:20px;line-height:20px;text-align:center;border-radius:50%;
background:#1f6feb;color:#fff;font-size:11px;margin-right:7px}
table{width:100%;border-collapse:collapse;font-size:12.4px;margin:6px 0 2px}
th{text-align:left;color:#8b949e;font-weight:500;border-bottom:1px solid #30363d;padding:6px 7px;white-space:nowrap}
td{padding:6px 7px;border-bottom:1px solid #21262d;vertical-align:top}
td.k{color:#58a6ff;white-space:nowrap;font-weight:600;font-size:12px}
td.ok{color:#3fb950;white-space:nowrap}
td.warn{color:#d29922}
.mono{font-family:ui-monospace,Consolas,monospace;font-size:11.8px}
.cards{display:grid;grid-template-columns:repeat(auto-fit,minmax(400px,1fr));gap:16px}
.card{background:#161b22;border:1px solid #30363d;border-radius:10px;padding:13px 16px}
.card h3{margin:0 0 8px;font-size:14px;color:#e6edf3}
.card ul{margin:0;padding-left:18px}.card li{margin:4px 0;font-size:12.8px;color:#c9d1d9}
.two{display:grid;grid-template-columns:1fr;gap:18px}
ul.plain{margin:6px 0 0;padding-left:18px}ul.plain li{margin:5px 0;font-size:13px}
@media(prefers-color-scheme:light){body{background:#fff;color:#1f2328}
h2{border-color:#0969da}.note{color:#59636e}.note code,.cell code{background:#f6f8fa;color:#0550ae}
.diagram{background:#fff;border-color:#d0d7de}
.bx{fill:#fff;stroke:#d0d7de}.bnd{stroke:#d0d7de}.ttl{fill:#1f2328}.bttl,.sub,.bhdr{fill:#59636e}
.edge{stroke:#0969da}.edgecfg{stroke:#6e7781}.lbl{fill:#1a7f37}.bdg{fill:#0969da}
.legend{color:#59636e}.legend b{background:#0969da}
th{border-color:#d0d7de;color:#59636e}td{border-color:#eff2f5}
td.k{color:#0550ae}td.ok{color:#1a7f37}td.warn{color:#9a6700}
.card{background:#fff;border-color:#d0d7de}.card h3{color:#1f2328}.card li{color:#24292f}}"""

MARKERS = """<defs>
<marker id="ah" markerWidth="9" markerHeight="9" refX="7.2" refY="3.1" orient="auto"><path d="M0,0 L7,3.1 L0,6.2 z" fill="#58a6ff"/></marker>
<marker id="ahb" markerWidth="9" markerHeight="9" refX="1" refY="3.1" orient="auto"><path d="M7,0 L0,3.1 L7,6.2 z" fill="#58a6ff"/></marker>
<marker id="ahg" markerWidth="9" markerHeight="9" refX="7.2" refY="3.1" orient="auto"><path d="M0,0 L7,3.1 L0,6.2 z" fill="#8b949e"/></marker>
</defs>"""


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def svg_boxes():
    out = []
    for (x, y, w, h, cls, title, lines) in BOXES:
        if w == 0 or not title:
            continue
        out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="9" class="bx"/>')
        out.append(f'<rect x="{x}" y="{y + 8}" width="4" height="{h - 16}" rx="2" fill="{CLS_COLOR.get(cls, "#8b949e")}"/>')
        out.append(f'<text x="{x + 12}" y="{y + 24}" class="ttl">{esc(title)}</text>')
        for i, ln in enumerate(lines):
            out.append(f'<text x="{x + 12}" y="{y + 45 + i * 18}" class="sub">{esc(ln)}</text>')
    return "\n".join(out)


def svg_edges():
    out = []
    for (d, cls, arw, badge, label, lx, ly, anc) in EDGES:
        m = ""
        if arw == "end":
            m = ' marker-end="url(#ahg)"' if cls == "edgecfg" else ' marker-end="url(#ah)"'
        elif arw == "both":
            m = ' marker-start="url(#ahb)" marker-end="url(#ah)"'
        out.append(f'<path d="{d}" class="{cls}"{m}/>')
        if label:
            out.append(f'<text x="{lx}" y="{ly}" class="lbl" text-anchor="{anc}">{esc(label)}</text>')
        if badge:
            cx, cy = {  # 角标圆心：取折线起点外侧
                "1": (368, 336), "2": (368, 588), "3": (680, 336), "4": (680, 588),
                "5": (700, 80), "6": (64, 250),
            }[badge]
            out.append(f'<circle cx="{cx}" cy="{cy}" r="9" class="bdg"/>'
                       f'<text x="{cx}" y="{cy + 3.5}" class="bt">{badge}</text>')
    return "\n".join(out)


def svg():
    parts = [f'<svg viewBox="0 0 1240 800" xmlns="http://www.w3.org/2000/svg" role="img">', MARKERS]
    parts.append('<rect x="40" y="120" width="1160" height="640" rx="12" class="bnd"/>')
    parts.append(f'<text x="56" y="744" class="bhdr">{esc(BOUNDARY)}</text>')
    parts.append(svg_edges())
    parts.append(svg_boxes())
    parts.append('</svg>')
    return "\n".join(parts)


def legend_html():
    items = "".join(f'<div><b>{n}</b>{esc(t)}</div>' for n, t in LEGEND)
    return f'<div class="legend">{items}</div>'


def tables():
    # 验证分层
    rows = "".join(
        f'<tr><td class="k">{esc(a)}</td><td>{esc(b)}</td><td>{esc(c)}</td><td class="ok">{esc(d)}</td></tr>'
        for a, b, c, d in VERIFY_LAYERS)
    lay = ('<table><thead><tr><th>层</th><th>手段（脚本 / TB）</th><th>覆盖</th><th>实测结论</th></tr></thead>'
           f'<tbody>{rows}</tbody></table>')
    # 签核判据
    rows = "".join(
        f'<tr><td class="k">{esc(a)}</td><td>{esc(b)}</td><td class="ok">{esc(c)}</td></tr>'
        for a, b, c in CRITERIA)
    crit = ('<table><thead><tr><th>判据</th><th>通过标准</th><th>实测结论</th></tr></thead>'
            f'<tbody>{rows}</tbody></table>')
    # 错误码
    rows = "".join(
        f'<tr><td class="k">{esc(a)}</td><td>{esc(b)}</td><td>{esc(c)}</td></tr>'
        for a, b, c in ERR_CODES)
    errs = ('<table><thead><tr><th>ERROR_CODE</th><th>含义</th><th>实测 / 通路</th></tr></thead>'
            f'<tbody>{rows}</tbody></table>')
    # 逐模块
    rows = "".join(
        '<tr><td class="k">{}</td><td>{}</td><td>{}</td><td>{}</td><td>{}</td><td>{}</td><td class="{}">{}</td></tr>'.format(
            esc(m), esc(f), esc(i), esc(o), esc(v), esc(s), "warn" if "⚠" in st else "ok", esc(st))
        for m, f, i, o, v, s, st in MODULE_TABLE)
    mods = ('<table><thead><tr><th>模块</th><th>功能</th><th>输入（需求）</th><th>输出（需求）</th>'
            '<th>验证测试方法</th><th>签核标准</th><th>状态</th></tr></thead>'
            f'<tbody>{rows}</tbody></table>')
    unsigned = "".join(f'<li><b>{esc(k)}</b>：{esc(t)}</li>' for k, t in UNSIGNED)
    return lay, crit, errs, mods, unsigned


def main():
    lay, crit, errs, mods, unsigned = tables()
    func = "".join(f"<li>{esc(x)}</li>" for x in OVERALL_FUNC)
    doc = f"""<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>EFHI-03 预处理 IP —— 验收签核表</title><style>{CSS}</style></head><body>
<h1>EFHI-03 预处理 IP：验收签核表<small>模块关系与输入输出 · 总体与逐模块 功能 / 验证 / 判据</small></h1>
<p class="note">证据来源：<code>docs/验证与验收判据.md</code> · <code>docs/接口与寄存器定义.md</code> ·
<code>msim/sim_*.log</code>（逐字节 + 协议 + 性能打点）· <code>synth/*.rpt</code>（时序与资源）· <code>msim/run_sim.bat</code>（一键复现）。
最近更新：10-16（v2 口径）—— 帧率 15 fps（预算 66.7 ms）· APS 4K 3840×2160 且 resize 由 FPGA 做（`ldr_path` 3×3 面积平均）· 窗终点语义 `WINDOW_END` · 真实 6 窗（4K）三处输出逐字节 PASS、整窗 23.12~26.60 ms。
本页由 <code>tools/gen_acceptance.py</code> 生成。</p>

<h2>一、模块关系与输入 / 输出需求</h2>
<div class="diagram">
{svg()}
{legend_html()}
</div>

<h2>二、总体：功能 / 验证方法 / 签核标准</h2>
<div class="cards">
  <div class="card"><h3>总体功能</h3><ul class="plain">{func}</ul></div>
</div>
<h3 style="font-size:14px;margin:16px 0 2px">验证方法（分层）</h3>
{lay}
<h3 style="font-size:14px;margin:16px 0 2px">签核判据（A1–A8）</h3>
{crit}
<h3 style="font-size:14px;margin:16px 0 2px">ERROR_CODE 语义与实测</h3>
{errs}

<h2>三、逐模块：功能 / 输入 / 输出 / 验证测试方法 / 签核标准</h2>
{mods}

<h2>四、未签核与待办</h2>
<div class="card"><ul class="plain">{unsigned}</ul></div>
</body></html>"""
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(doc)
    print(f"[生成] {OUT}  ({len(doc)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
