"""Assemble a source-located engineering audit from the read-only index."""
from pathlib import Path
import json
import sys
WEB=Path(__file__).resolve().parents[1];ROOT=WEB.parent;GEN=WEB/'public/generated'
def load(n):return json.loads((GEN/(n+'.json')).read_text(encoding='utf-8'))
def ref(path,needle,label=None):
    p=ROOT/path;lines=p.read_text(encoding='utf-8-sig',errors='replace').splitlines();n=next((i for i,s in enumerate(lines,1) if needle in s),1)
    return f'[{label or p.name} L{n}](../../{path}#L{n})'
def main():
    modules=load('modules');files=load('source-index');tbs=load('testbenches');funcs=load('functions')
    parts=['''# 源码分析与网站数据映射

本报告针对当前本地交付包，只读分析原始工程。实际根目录为 `graduation_project/`，网站全部新增文件在 `web/`。它不是已完成 Vivado elaboration 的网表报告，也不替代 RTL、时序或真板验收。

## 目录与分析范围

扫描原工程全部文件并计算 SHA256；文本白名单生成按需加载快照。覆盖 model、rtl、sim、scripts、constraints、docs、references、tools、test_data，及根目录学习笔记。六个 Word 需求文档提取 OOXML 正文/表格文字；未解析图像、图形关系或版式，因此不从 Word 图形推断硬件连接。二进制只生成有上限的预览和统计，不复制全量文件。

当前目录无 `.git`，不能声明 Git 工作树干净或推定 commit。README 中的历史 hash 只属于历史记录。`docs/original-hashes.json` 是开发前原文件哈希基线；`npm run check-data` 验证原硬件工程，并把工作期间用户同步更新的根目录笔记单独记录。

## 证据优先级与版本规则

实际 RTL 运算/绑定、Tcl 的实际配置/连接命令优先于旧注释和旧设计规划。需求以 `需求基线与预算_v2.md` 的 15 FPS、4K FPGA resize 为目标；实现状态仍以实际源代码判断。系统框图是从源码整理的逻辑连接视图，不能当成当前缺失的 XSA/BD 文件。

| 对象 | 当前可核实结论 | 不应沿用的旧信息 |
|---|---|---|
| 帧率 | 15 FPS，66.6667 ms/帧目标 | 30 FPS / 33.3 ms |
| 输入 APS | 3840×2160 BGR888；FLAGS[2] 开启 FPGA resize | PS 已缩放、IP 永远不 resize |
| Q12 | B=28，K_Q=879609302 / 439804651，只保留常量乘移 | B=16、可选组合精确除法分支 |
| 控制 PS 端口 | 实际连接命令使用 HPM0_FPD | create_project 顶部示意的 HPM0_LPD |
| mux | 默认 axi_master_mux_multi；USE_MUX_SERIAL 回退 | 将串行基线当默认 |
| EV / APS 读取 | 两套独立 MM2S DataMover，接独立 AXI 主口 | 全部输入读取仍由共享 mux 承担 |
| Scratch | SCRATCH_NATIVE=0 为 top 默认；=1 走 native PL DDR | 文件存在就意味着 BD 已生成双 DDR |
| 累加 | 每引擎单未完成，冲突表仍 TODO | 多引擎即任意多笔同址 RMW 并发 |
| 双缓冲 | 正常排空后切 Scratch A/B 面 | 同时处理两帧或自动切换输出地址 |
| 验证 | 历史报告与本次网页/Python 测试区分 | Testbench 存在即 PASS |

''']
    evidence=[('v2 需求','graduation_project/docs/需求基线与预算_v2.md','15 fps'),('Q12 运算体','graduation_project/rtl/q12_weight.sv','唯一实现'),('常量与寄存器','graduation_project/rtl/efhi_preprocess_defs.svh','KQ_SHIFT_B'),('PS 控制连接','graduation_project/scripts/create_project.tcl','zynq_ultra_ps_e_0/M_AXI_HPM0_FPD'),('DataMover 独立主口','graduation_project/scripts/add_dm_axim.tcl','efhi_0/M_AXI_EV axi_smc_data/S01_AXI')]
    parts.append('证据：'+ '；'.join(ref(p,n,l) for l,p,n in evidence)+'。\n\n')
    parts.append('''## Python 参考链与数值边界

`preprocess_one_window(records,t0,T_us,mode,weight_mode)` → `unpack_records` → `events_to_voxel_q12` → `quantize_int8` → `absmax`。返回 Q12 CHW、INT8 CHW、M 和饱和标志；写 DDR Golden 前由 `chw_to_hwc` 转成连续 HWC。

Event2D 是小端结构：x:uint16@0，y:uint16@2，p:uint8@4，pad:3B@5，t:uint64@8，总长 16B。0/1 极性变为 −1/+1。`slice_windows` 包装 trigger/grid 两种 searchsorted 切窗，半开区间，重复微秒整体归属同一个窗；它是软件原型，不表示 v2 必须由 PS 预切小文件。

Q12 先计算 round_half_even(dt×16384/T)，再拆 bin 和小数权重。权重守恒 4096；ROI 左闭右开为 [240,1040)×[60,660)。INT8 按整个张量的全局 M 计算，不按通道单独归一化；M=0 全零。legacy 是 trunc(127V/M+0.5)，不是对正负对称的 round。

**累加溢出行为差异：**Python 的实际代码在 int64 体素中 `np.add.at`，结束后检测并 clip 成 int32；RTL `sat_add32` 是每笔更新饱和。若发生溢出后又有反向贡献，两者可能不同。不得将注释“按事件顺序饱和”当作 Python 当前实现的严格证明。

`ldr_prepare` 只做 ROI 裁剪/BGR→RGB，没有完整 resize。已有输入的生成器 `gen_golden_from_events.py` 另有 `resize3x3_area`；完整 4K 路径应由这一独立步骤与 RTL 对照。`gen_golden_real.py` 是 0 字节，不能当执行入口。Golden 生成脚本有外部数据/旧布局依赖，本次未执行会写原 Golden 的生成命令。

### 实际 model 函数索引

| 函数 | 参数 | 源码行 | 直接调用表达式 |
|---|---|---|---|
''')
    for f in funcs:
        if f['path'].startswith('graduation_project/model/'):
            parts.append(f"| `{f['name']}` | `{f['signature'].replace('|',' / ')}` | [{Path(f['path']).name}:{f['line']}](../../{f['path']}#L{f['line']}) | {', '.join('`'+x+'`' for x in f['calls']).replace('|',' / ')} |\n")
    parts.append('''
## RTL 层次：直接实例、条件分支和内部功能

词法提取按 default、USE_MUX_SERIAL、NATIVE_SIM、NATIVE_SIM+USE_REAL_DM 四组宏配置分别屏蔽非活动分支，使用平衡括号读取参数与命名端口绑定。保持源行号；不执行 generate 展开、常量求值、include 全展开或厂商 wrapper elaboration。端口位宽保留表达式，不猜测未知参数。

默认 top 的直接实例包括 u_ctrl、u_clear、u_evt_reader、u_q12、u_absmax_quant、u_ldr、u_dm_ev_cmd、u_dm_ev、u_dm_aps_cmd、u_dm_aps、u_axi_mux、u_ui_mig，以及 g_eng[ge].u_eng（NUM_ENGINES 默认 4）。g_ui_chan.u_mux_ui 只在 SCRATCH_NATIVE=1 生成。

`quant_core` 的父实例是 absmax_quant 的生成阵列；`mig_ui_master` 在 ui_async_bridge 内，桥内另有四个 ui_afifo（cmd/wdata/rdata/commit）。`scratch_channel`、`irq_bridge`、`axi4_to_mig_ui` 没有在当前 top 中直接实例化，不能仅凭功能分组把它们画成 top 子节点。top 的 IRQ 来自 ctrl_regs 的 W1C 锁存路径。

NATIVE_SIM 分支使用 DataMover 行为模型；USE_REAL_DM 只替换 EV 分支，APS 仍有行为模型路径。默认综合外壳依赖 `axi_datamover_core` 厂商 IP，不能把外壳源码存在当作交付依赖齐全。

### Module 覆盖表

| Module | 源码 | 端口数 | 默认参数 | 时钟触发信号 | 状态 |
|---|---|---|---|---|---|
''')
    for m in modules:
        params='; '.join(x['name']+'='+x['default'] for x in m['parameters']).replace('|',' / ')
        parts.append(f"| `{m['id']}` | [{Path(m['sourcePath']).name}:{m['line']}](../../{m['sourcePath']}#L{m['line']}) | {len(m['ports'])} | `{params or '无'}` | {', '.join(m['clockDomains'])} | {', '.join(m['states']) or '无独立枚举'} |\n")
    parts.append('''
完整方向、位宽、参数、父/子实例、实际信号绑定、状态转移源码片段与直接 TB 引用在 `public/generated/modules.json`。`instances.json` 保留每个宏配置；`connections.json` 仅表示相同简单信号在子实例 output→input 间的词法绑定，不含组合赋值推导，不能冒充完整网表。网站统一说明位于 `src/data/catalog.ts`，多个页面共用 module ID。

## 调度、反压与排空

正常流程：T_IDLE → [T_CLEAR] → T_EVT → T_SCANQUANT → T_LDR → T_DRAIN → T_DONE → T_IDLE。

T_CLEAR 必须同时满足 clr_started、clr_done、mux_outstanding=0 才放行；这保护连续窗口中旧 done 电平与清零覆盖问题。EVT 的目标引擎忙时反压；DataMover 数据通过 VALID/READY 消费。absmax_quant 第一遍扫描求 M，随后计算倒数，第二遍 FIFO 预取并 8 路量化，4 拍 INT32 输入形成一个 256-bit INT8 输出拍。

T_LDR 可由 LDR_ENABLE 关闭跳过。T_DRAIN 等待 drain_ok，包含 AXI 在途和 UI/引擎收尾；正常完成才翻 pingpong。有 ABORT / SOFT_RESET 优先进入排空，排空后回 IDLE，并同步清理调度状态。没有单独 T_ERROR/T_ABORT 枚举；错误码、看门狗及中止的逻辑应在 top/ctrl_regs 阅读，网页未模拟真实时钟的错误恢复。

''')
    parts.append('状态机证据：'+ref('graduation_project/rtl/efhi_preprocess_top.sv','typedef enum')+'；排空证据：'+ref('graduation_project/rtl/efhi_preprocess_top.sv','assign drain_ok')+'。\n\n')
    parts.append('''## PS / PL、DDR 与增量构建

create_project 配置 `xczu15eg-ffvb1156-2-i`，PL0 100MHz；实际控制接 HPM0_FPD→SmartConnect→S_AXI，数据 SmartConnect→HP0_FPD。增量 `add_dm_axim` 将数据 SmartConnect 扩为三个 SI，接 M_AXI / M_AXI_EV / M_AXI_APS，共享 HP0；并对接口配置 99,999,001Hz。控制基地址使用 assign_bd_address，顶部注释 0xA0000000 不是当前 XSA 分配证据。

单 DDR：Scratch 清零/RMW/扫描和输入输出均在 PS DDR。双 DDR：输入/输出仍 PS DDR，只有 Scratch 经 u_mux_ui → ui_async_bridge → mig_ui_master → MIG native UI → PL DDR。u_axi_mux 恒 USE_NATIVE_PL=0，不能把两个实例的 RDATA 混合；SCRATCH_NATIVE 是编译/参数选择而非运行时 UI 开关。

UI 配置 DDR4-2400、4:1 对应 300MHz；100MHz 发出的 app_en 不能直接跨域。桥用四条 Gray FIFO（cmd/wdata/commit 深度 8，rdata 深度 32，按实例参数），MIG 校准状态 ddr_ready/init_calib_complete 是启动条件之一。AXI 字节地址和 UI app_addr 的地址单位由 mig_ui_master 映射，网页不固定猜测外部物理映射。

**构建资产缺口：**sw/、ip_repo/ 为空；package_ip 仍假设 rtl/rtl 与 scripts/rtl/efhi_preprocess_ip_wrap.v 等旧布局，wrapper 未包含；增量脚本引用 fpga/vivado_proj_t22 等既有工程。单个 create_project 不能代表所有后续 MIG/DataMover 修改已纳入，也不能在本包直接保证 bitstream 重建成功。未运行任何可能改写原工程的 Tcl/修补工具。

## 数据大小、逻辑流量与实际请求

| 数据 | HWC 或规格 | 字节 |
|---|---|---|
| Event2D | N×16B | 16N |
| APS 4K | 2160×3840×3 UINT8 | 24,883,200 |
| 720P 完整逻辑图像 | 720×1280×3 UINT8 | 2,764,800 |
| Q12 Scratch 一面 | 600×800×5 INT32 | 9,600,000 |
| Event Tensor | 600×800×5 INT8 | 2,400,000 |
| LDR Tensor | 600×800×3 UINT8 | 1,440,000 |

MB=10^6B，MiB=2^20B。以上均为紧密逻辑大小，实际内存区域需考虑 stride/align/双面预留。Scratch 默认为 2,400,000 个元素、300,000 个 256-bit beat；部分早期 RTL 注释错写 1,200,000，应以 9,600,000/4 计算。

APS 逻辑顺序是先 3×3 面积平均到 DVS 坐标系再裁 ROI/换色，但 RTL 不落完整 720P 帧。当前每输出行读取 3×11520=34560B 的完整源行，再补齐到 2048B 倍数，即 34816B；600 行 = **20,889,600B**。ROI 有效像素输入为 2400×1800×3=12,960,000B，旧预算使用后者，不能将其当本次 RTL 请求长度。补齐还可能包含相邻行前缀字节，但 RTL 保留有效原始行区计算。

''')
    parts.append('实际行请求证据：'+ref('graduation_project/rtl/ldr_path.sv','DM_BTT_MAX')+'；请求地址/长度：'+ref('graduation_project/rtl/ldr_path.sv','rd_bytes <= 16\'(r3_bytes_pad)')+'。\n\n')
    parts.append('''## Golden 资产一致性检查

预览工具重新读取文件大小/哈希，不直接信任 Manifest。以下为交付文件和声明之间的差异，不修改原始数据来迎合声明；存在差异时不能在同一配置下直接当可信 Golden 对照。

| 数据集 | 文件 | Manifest 字节 | 实际字节 | SHA256 |
|---|---|---|---|---|
''')
    for p in sorted((GEN/'previews').glob('*.json')):
        d=json.loads(p.read_text(encoding='utf-8'))
        for c in d['manifestChecks']:
            if c['sizeMatch'] is False or c['sha256Match'] is False:
                parts.append(f"| {Path(d['dataset']).name} | `{c['name']}` | {c.get('expectedBytes')} | {c.get('actualBytes') if c.get('actualBytes') is not None else '缺失'} | {'不符' if c['sha256Match'] is False else '未核对/缺失'} |\n")
    parts.append('''
真实窗口目录中部分事件文件已是约 10MB 全帧数据，而 Manifest 仍按约 1–1.6MB 的窗口切片声明。frame_w1 的 Q12/INT8 哈希也与清单不符。其 APS/LDR 资产的缺失不能靠路径名补造。合成/4K 夹具与真实数据需分别选择，APS 图像也可能是人工测试图案。

预览策略：Event2D 全文件统计后最多等间距取 3000 条；Q12/INT8 使用每通道 8×8 区块绝对值最大元素（保留原坐标并对应同一 INT8 元素），显示 100×75；APS 最近邻生成 160×90 RGB 缩略图。每组 JSON 小于 1MB，按数据集懒加载。用户显式加载本地 Event2D 只读前 3000 条；显式 Q12/INT8 仅接受固定尺寸，再提供精确像素查询。

## Testbench、入口和历史记录

源码存在 Testbench 不等于已通过。下表列出直接类型引用到的 DUT 和检查代码数量；检查条件、$fopen/$readmem、$fatal/$error/assert 片段及 .do/Tcl 入口在 `testbenches.json`。未找到入口的保留为待人工适配；工具不自动执行历史修补脚本。

| TB | 直接 DUT 引用 | 检查/激励匹配行数 | 本次 RTL 运行 |
|---|---|---|---|
''')
    for t in tbs:parts.append(f"| [{t['id']}](../../{t['path']}) | {', '.join(t['dut']) or '外部 BD / IP / 接口'} | {len(t['checks'])} | 未运行 |\n")
    parts.append('''
2026-11-02 交接明确区分近板级数据回归与完整 BD 集成检查。PS VIP 数据注入受限，完整 BD 不能可靠承担当时的数据验收；真板 ACCEPTED=0 尚未定位。10-16 资源文档 §8 记录修复后 27,030 LUT / 24,220 FF / 36 BRAM / 74 DSP、WNS +0.825ns，属于特定历史综合条件（SYNTH_KQ_ONLY / 100MHz / OOC）；不是当前全部 DataMover/native 改造后的资源结果。旧 §1 的 BRAM=0 已作废。

## 网站数据映射与刷新

| 产物 | 来源/用途 |
|---|---|
| project.json | 索引统计、版本与缺失资产提示 |
| source-index.json + sources/*.json | 原始路径、大小、SHA256、按需文本快照；不允许网页写回 |
| modules.json | 声明、ANSI 端口/位宽、参数、状态、父/子实例、行号 |
| instances.json / connections.json | 条件词法实例 / 简单同名信号绑定（非网表） |
| functions.json | Python AST 函数、实际签名、文档串与调用表达式 |
| registers.json | defs 偏移及 ctrl_regs 写解码；保留读写属性不确定性 |
| state-machines.json | 实际状态和赋值位置/上下文；非形式化完整转移验证 |
| testbenches.json | 所有 TB 的检查/激励片段、DUT、入口与工具 |
| datasets.json | 原 Manifest 声明，保留历史不一致 |
| preview-index.json + previews/*.json | 文件清单、实际统计、受限预览、大小/哈希一致性 |
| documents.json | Markdown 与学习笔记索引 |
| src/data/catalog.ts | 人工核对的语义说明、算法/格式与逻辑流图定义 |

运行 `npm run refresh-data` 重新扫描和生成预览；模块 ID 是 module 名，函数 ID 是路径::函数名，源码引用为 path+line。新增 RTL 会自动进入词法索引，语义说明需在 catalog.ts 中补充；没有确认的关系不自动推断。

## 尚需后续验证

1. 用匹配 Vivado 版本补齐厂商 IP、纯 Verilog wrapper、BD/XSA/PS 软件，再展开确认完整层次和地址分配。
2. 对当前源码执行算术、单模块、IP Golden、native UI/CDC 和板级测试；特别处理不一致 Manifest 与 full-frame 输入配置。
3. 检查累加溢出后反向贡献时 Python 与 RTL 的差异；本网站不修改原算法来掩盖差异。
4. 对实际实现后的资源、WNS/TNS、DDR 带宽和帧延迟重新测量。教学估算不保证达标。
5. 宏注释中的 CLEAR_CTRL bit1/2 不在当前写解码实现中，寄存器兼容功能需进一步核对；REG_SKEW_US 保留宏但写入被忽略。

网页与测试实际运行结果请见 `测试与验收记录.md`，不将该记录解释成 FPGA 工程验收。
''')
    (WEB/'docs/源码分析与网站数据映射.md').write_text(''.join(parts),encoding='utf-8')
    print('Wrote source-located analysis report.')
if __name__=='__main__':
    sys.stdout.reconfigure(encoding='utf-8');main()
