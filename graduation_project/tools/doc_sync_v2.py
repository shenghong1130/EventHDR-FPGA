#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""doc_sync_v2.py —— v2 口径批量校正（文档 6 篇 + 生成器 4 个）

依据 code-explorer 扫描清单，逐处替换过时口径：
  (a) EVT_ADDR/REC_COUNT 改为"全帧基址/全帧条数 + IP 自定位"
  (b) 窗起点/定位职责（WINDOW_END、t0 由 IP 自算、EVT_SEEK 默认关闭）
  (c) DROPPED 语义（不再含窗外）
  (d) 旧预算/帧率/尺寸（33.3ms→66.7ms 等）
  (e) §2.7 错误结论作废并更正
  (f) 编译宏纪律（TB_APS4K / EVT_SEEK / WIN_IDX / 全量编译）
"""
import io, os

ROOT = os.path.dirname(os.path.abspath(__file__)) + os.sep + ".."
miss = []


def rd(p):
    return io.open(os.path.join(ROOT, p), encoding="utf-8").read()


def wr(p, s):
    io.open(os.path.join(ROOT, p), "w", encoding="utf-8").write(s)


def rep(path, pairs):
    s = rd(path)
    n = 0
    for a, b in pairs:
        if a in s:
            s = s.replace(a, b)
            n += 1
        else:
            miss.append("%s: %s" % (path, a[:56]))
    wr(path, s)
    print("  [%d/%d] %s" % (n, len(pairs), path))


# ---------- ① §2.7 作废并更正（最重要）----------
rep("docs/真实数据吞吐与4K_resize方案.md", [
    ("### 2.7 【v2】窗定位(seek) 与 mux 事件读的耦合（2026-10-16 发现，未解决）",
     "### 2.7 【v2】窗定位(seek)：曾误判为 mux 耦合，**已证伪** —— 真因 = TB 布局重叠 + 编译宏漏加\n\n"
     "> **更正（2026-10-16 晚，取证结论）**：曾怀疑\"1-beat 探测读踩坏 mux 的事件读段间续传上下文\"—— **该假设已证伪**。\n"
     "> 真因（诊断打印佐证）：evt_reader 永久停 S_IDLE 且 `sk_lo=sk_hi=524288`，而 **524288×16B = 8,388,608B = 正好 APS 基址 8MB**\n"
     "> ⇒ **TB 内存布局重叠**：全帧事件流 0~10.5MB 撞 APS@8MB ⇒ 事件索引 ≥524,288 的记录被 APS 覆盖\n"
     "> ⇒ seek 探测读到 APS 像素当时间戳 ⇒ 收敛到错误位置 ⇒ `st_beats=0` ⇒ `done` 脉冲过早 ⇒ TB 等不到 done ⇒ TIMEOUT。\n"
     "> 另有**编译宏漏加**：漏 `+define+TB_APS4K` ⇒ 32MB 档 ⇒ 4K APS 被截断 + 事件区与 APS 重叠（曾表现为\"三条输出全错\"）。\n"
     "> **修复**：TB 布局改五段互不重叠（事件@0 · APS@11MB · scratch@36/46 · 输出@56/58.5，共 60MB）；\n"
     "> seek 单元扩到 **5 用例**（新增\"窗在帧后\"\"窗尾越界\"，并把区外幽灵记录 ts 毒化为全 F）**全 PASS**；\n"
     "> **6 个真实窗在 seek 开/关两档均三条输出逐字节 PASS**（seek 开：evt 0.44~0.79M 拍、整窗 23.1~26.6ms；关：1.32~1.62M 拍、32~35ms）。"),
    ("**根因假设 ✓（高度可疑）**：探测读是**独立的 1-beat EV 类目读**，与随后主突发在同一类目背靠背",
     "**（已证伪，保留备查）根因假设**：探测读是**独立的 1-beat EV 类目读**，与随后主突发在同一类目背靠背"),
    ("**下一步（顺序 ✓）**\n1. 先写**能抓到的测试**（TDD ✗→✓）：在 mux 单元级或 E2E 造\"1-beat 探测读 + 长突发\"序列，断言数据归属正确\n"
     "2. 修 mux：让探测读**不污染**事件读续传上下文（独立 kind，或探测后强制重同步 ✓）\n"
     "3. 复跑真实 6 窗（全帧口径 + `+WIN_IDX=n`）⇒ 应三条逐字节 PASS ✓ 且整窗 ≈15 ms ✓",
     "**后续（已完成）**：不必改 mux；修 TB 布局与编译纪律即可（见上方更正）。\n"
     "**编译纪律（血泪）**：① 改 RTL 必须全量 `vlog -sv -work work +incdir+../rtl/rtl ../rtl/rtl/*.sv ../rtl/tb/tb_efhi_preprocess.sv`；\n"
     "② 跑 4K 窗必须 `+define+TB_APS4K`（60MB 内存档），跑 720P 主套件**绝不能**带该宏；\n"
     "③ 单元 `tb_evt_seek` 需 `+define+EVT_SEEK`；seek 默认关闭（opt-in）。TB 用 `+WIN_IDX=n` 指定窗（`t_end = 帧首 ts + (n+1)×T`）。"),
])

# ---------- ② 接口与寄存器定义 ----------
rep("docs/接口与寄存器定义.md", [
    ("| **`0x78/0x7C`** | **`EVT_ADDR`** | RW | **本窗事件记录起始字节地址（PS 写时对齐得到）** |",
     "| **`0x78/0x7C`** | **`EVT_ADDR`** | RW（可回读） | **全帧（67 ms）事件流起始字节地址**（v2：PS 给**全帧基址** ⇒ **由 IP 自行定位窗**，宏 `EVT_SEEK`，默认关闭） |"),
    ("| **`0x80`** | **`REC_COUNT`** | RW | **本窗记录数**（16 B 记录条数） |",
     "| **`0x80`** | **`REC_COUNT`** | RW（可回读） | **全帧记录条数**（16 B/条；frame 649,764 / frame1 657,154）—— v2 起**非**\"窗内条数\" |"),
    ("| `0x30` | `DROPPED` | RO | 本窗丢弃事件数（时间窗外 / ROI 越界 / beat 余量，三类之和） |",
     "| `0x30` | `DROPPED` | RO | 本窗丢弃事件数 = **窗内但 ROI 越界 + beat 边界余量**（v2：**不再含\"窗外记录\"**，窗外根本不读） |"),
    ("`DROPPED` 为三类丢弃之和：时间窗外（含 beat 余量与 `SKEW_US` 段）+ 窗内 ROI 越界",
     "`DROPPED`（v2 口径）= **窗内但 ROI 越界** + beat 边界余量（**不含窗外**；窗外不读）"),
    ("1) 写 WINDOW_ID / WINDOW_START / FLAGS / WINDOW_US",
     "1) 写 WINDOW_ID / **WINDOW_END**（窗终点 t_end = aps_ts_end）/ FLAGS / WINDOW_US"),
    ("2) 写 EVT_ADDR / REC_COUNT（本窗定位结果）",
     "2) 写 EVT_ADDR / REC_COUNT（**全帧基址与全帧条数**，IP 自定位窗）"),
    ("| `0xA0` | `APS_STRIDE` | RW | 行跨度（默认 1280×3 = 3840 B） |",
     "| `0xA0` | `APS_STRIDE` | RW | 行跨度（复位默认 720P：1280×3 = 3840 B；**v2 4K 须由 PS 写 11520**） |"),
    ("PS 按曝光结束 / trigger 定义 `t_end`...写入 `WINDOW_START / EVT_ADDR / REC_COUNT`",
     "PS 按曝光结束 / trigger 定义 `t_end`...写入 **`WINDOW_END`** / **全帧** `EVT_ADDR` / **全帧** `REC_COUNT`"),
    ("APS 4K→720p 缩放 | PS 侧完成（IP 只按 1280×720 输入处理）",
     "APS 4K→720P 缩放 | **由 FPGA（IP）完成**（`FLAGS[2]=RESIZE3X3`，等价 cv::resize INTER_AREA）"),
])

# ---------- ③ 窗口切分与定位方案：顶部权威更正 ----------
rep("docs/窗口切分与定位方案.md", [
    ("> ⚠ **v2 口径（2026-10-16）**",
     "> ⚠⚠ **v2 重大更正（2026-10-16 晚）**：下文 §1–§8 正文为 v1 旧口径，**已作废**（彼时假设\"PS 按窗切分并给窗内 (EVT_ADDR,REC_COUNT)、IP 不做定位\"）。\n"
     "> **现行口径**：PS 给 **全帧基址 + 全帧条数** ⇒ **IP 必须自行定位窗** —— 已实现\"两段二分（start=首个 ts≥t0、end=首个 ts≥t1）+ 精确突发\"，宏 `EVT_SEEK` 启用、**默认关闭**（默认整帧顺流 + 时间过滤，功能正确但耗时 ∝ 全帧）；\n"
     "> `DROPPED` = 窗内但 ROI 越界 + beat 余量（不含窗外）。详见《需求基线与预算_v2.md》与《真实数据吞吐与4K_resize方案.md》§2.7。\n>\n> ⚠ **v2 口径（2026-10-16）**"),
])

# ---------- ④ 验证与验收判据：补 A9~A14 ----------
rep("docs/验证与验收判据.md", [
    ("| A8 | 实时性 |",
     "| **A9** | **统计闭环** | `ACCEPTED + DROPPED = 读入记录数`；且各真实窗 `ACCEPTED` 与清单逐一吻合（frame_w0 48562 · frame_w1 48514 · frame_w6 33978 · frame1_w0 38310 · frame1_w3 38244 · frame1_w6 27053） |\n"
     "| **A10** | **voxel_q12 逐字节** | 差异 **0 / 9,600,000 B**（与 event_int8 2,400,000、ldr_u8 1,440,000 三者同判） |\n"
     "| **A11** | **编译宏纪律** | ① 改 RTL 必须**全量编译** `vlog -sv -work work +incdir+../rtl/rtl ../rtl/rtl/*.sv ../rtl/tb/tb_efhi_preprocess.sv`；② 4K 窗必须 `+define+TB_APS4K`（60MB 档），720P 主套件**绝不能**带；③ 单元 `tb_evt_seek` 需 `+define+EVT_SEEK` |\n"
     "| **A12** | **seek 两档** | `EVT_SEEK` 默认**关闭**与**开启**两档，6 个真实窗三条输出**均须逐字节 PASS**（开：evt 0.44~0.79M 拍 / 整窗 23.1~26.6ms；关：1.32~1.62M 拍 / 32~35ms） |\n"
     "| **A13** | **单元用例** | `tb_ldr_resize` **9/9**（用例 10 真实数据版按 `LDR_REAL_CASE` 门控，属单元读桩问题非 RTL）；`tb_evt_seek` **5/5**（含窗在帧后 / 窗尾越界） |\n"
     "| **A14** | **综合时序（100 MHz）** | Vivado 综合通过 · **WNS ≥ 0** · Block RAM ≈9~12 · LUT 无显著恶化（待执行，见 srcbuf 3-bank 改造） |\n"
     "| A8 | 实时性 |"),
])

# ---------- ⑤ 需求基线 v2 ----------
rep("docs/需求基线与预算_v2.md", [
    ("每 10 ms 窗事件数 | — | **≈ 97,000 条** ✓（PS 按窗切分并写 `REC_COUNT` ✓，IP 不读无关数据 ✓）",
     "每 10 ms 窗事件数 | — | **≈97,000 条**（窗内）／**全帧 ≈650k 条**（v2：PS 写**全帧** `REC_COUNT`，**IP 自行定位窗**，宏 `EVT_SEEK` 默认关闭）"),
    ("事件窗过滤（`window_end/window_us`） | 已实现 ✓（IP 只读窗内记录 ✓ 代价 ≈0 ✓）",
     "事件窗过滤（`window_end/window_us`） | 已实现；**窗定位（两段二分 seek）** 已实现（`EVT_SEEK`，默认关闭；开：evt 0.44~0.79M 拍，关：1.32~1.62M 拍）"),
])

# ---------- ⑥ 带宽与时序预算：补 seek 两档实测 ----------
rep("docs/带宽与时序预算.md", [
    ("# 带宽与时序预算",
     "# 带宽与时序预算\n\n> ⚠ **v2 实测补充（2026-10-16）**：事件读拍数按 seek 两档 —— **seek 关（默认）**：evt **1.32~1.62 M 拍**（整帧顺流，13~16 ms）；**seek 开**：evt **0.44~0.79 M 拍**（4.4~7.9 ms）。\n"
     "> T_SCANQUANT 628,269 拍（6.28 ms）· T_LDR(4K+resize) 1,241,964 拍（12.42 ms）；整窗 23.1~26.6 ms（seek 开）/ 32~35 ms（seek 关），预算 66.7 ms（15 fps）。"),
])

# ---------- ⑦ 生成器 ----------
rep("tools/gen_perf_page.py", [
    ("BUDGET_CYC = 3330000", "BUDGET_CYC = 6666667     # v2：15 fps ⇒ 66.7 ms @100MHz（原 33.3 ms @30fps）"),
    ("实测波形 + 阶段打点（msim 全量回归：200 k 事件 + 5 帧 LDR）",
     "实测波形 + 阶段打点（v2：真实 4K 窗 6 个 + 合成 720P 基线；seek 开 23.1~26.6 ms / 关 32~35 ms）"),
])
rep("tools/gen_design_docx.js", [
    ('["0x10/0x14", "WINDOW_START", "RW", "64 位窗口起点（事件时基）"]',
     '["0x10/0x14", "WINDOW_END", "RW", "64 位窗口终点 t_end（=aps_ts_end）；t0=t_end−T 由 IP 自算"]'),
    ('["0x78/0x7C · 0x80", "EVT_ADDR / REC_COUNT", "RW", "事件记录起始地址与条数"]',
     '["0x78/0x7C · 0x80", "EVT_ADDR / REC_COUNT", "RW", "全帧事件基址与全帧条数（IP 自行定位窗，宏 EVT_SEEK）"]'),
    ("EVT_ADDR + REC_COUNT；本窗约 20 万条（含丢弃）",
     "EVT_ADDR + REC_COUNT；全帧约 65 万条（IP 自定位窗，默认整帧顺流/可选二分）"),
])
rep("tools/gen_if_map.py", [
    ('"本窗记录数、事件基址', '"全帧记录数、全帧事件基址'),
    ('"本模块为读发起方：段读 EVT_ADDR 起 REC_COUNT 条 + beat 对齐余量；返回数据入本地缓存，多读由时间过滤丢弃"',
     '"本模块为读发起方：v2 由 IP 自行定位窗（宏 EVT_SEEK：两段二分 + 精确突发；默认整帧顺流）⇒ 段读 EVT_ADDR 起若干条；返回数据入本地缓存，窗外由时间过滤丢弃"'),
])

print("=== 未命中（需人工确认）===" if miss else "=== 全部命中 ===")
for m in miss:
    print("  ⚠", m)
