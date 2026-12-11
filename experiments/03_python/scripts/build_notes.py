"""Build engineering tables from the live tree and saved experiment evidence."""
from pathlib import Path
import ast
import json
import re

ROOT=Path(__file__).resolve().parents[3]
BASE=ROOT/'experiments/03_python'
ORIG=ROOT/'graduation_project'
NAMES=['01_EventHDR-FPGA_项目背景与理论基础.md','02_项目目录结构与代码框架.md','03_Python算法原理与复现.md',
       '04_RTL模块原理与功能仿真.md','05_IP核封装与Vivado工程构建.md','06_PS与PL软硬件协同及板级复现.md','07_性能分析与优化.md']
STAGES=['理论学习','工程学习','软件算法复现','硬件算法复现','FPGA工程复现','系统复现','研究与创新']
TASKS=['理解成像、算法、硬件与系统概念','定位目录、数据、源码职责与工程连接','执行原 Python、检查中间结果与 Golden','理解 RTL 并运行模块与顶层功能仿真','封装 IP、修复构建依赖并生成 Vivado 工程','完成 PS/PL 接口、缓存管理与板级验证','在正确性基线上测量并优化性能']

def write(path,text):
    path.write_bytes((text.strip()+'\n').encode('utf-8'))

def roadmap(current):
    lines=['## 七阶段学习路线','','| 阶段 | 文档 | 核心任务 |','|---|---|---|']
    for i,(stage,name,task) in enumerate(zip(STAGES,NAMES,TASKS),1):
        label=f'{i:02d} {stage}'+('（当前章节）' if i==current else '')
        doc=f'[{name}]({name})' if i<=3 else name
        values=[label,doc,task]
        if i==current: values=[f'**{v}**' for v in values]
        lines.append('| '+' | '.join(values)+' |')
    return '\n'.join(lines)+'\n\n'

def link(path,label=None):
    return f'[{label or path.name}]({path.relative_to(ROOT).as_posix()})'

def table(headers,rows):
    def cell(s): return str(s).replace('|',' / ').replace('\n','<br>')
    return '\n'.join(['| '+' | '.join(headers)+' |','|'+'---|'*len(headers)]+['| '+' | '.join(map(cell,r))+' |' for r in rows])+'\n'

def tree(directory,names=None):
    entries=sorted(directory.iterdir()) if names is None else [directory/n for n in names]
    return '```text\n'+directory.name+'/\n'+'\n'.join(('`-- ' if i==len(entries)-1 else '|-- ')+p.name+('/' if p.is_dir() else '') for i,p in enumerate(entries))+'\n```\n'

def update01():
    p=ROOT/NAMES[0]; s=p.read_text(encoding='utf-8')
    if '## 七阶段学习路线' in s: return
    s=s.replace('本文是基于 `graduation_project.zip` 编写的独立学习笔记','本文是基于当前 `graduation_project/` 资料包编写的独立学习笔记')
    s=s.replace('## 目录',roadmap(1)+'## 目录',1)
    insert='''### 0.3 理论数据来源与本地验证边界（2026-12-11 核查）

实际应用中，DVS 来自事件传感器，APS 来自配对的帧相机；采集服务负责解码、时间配对、空间配准及 DDR 缓冲管理。当前 EFHI-03 IP 的输入是已解码的 **Event2D 记录**，不是 EVT3 编码流。PS 配置输入物理地址、全帧记录数与 WINDOW_END；默认顺流过滤时间窗，EVT_SEEK 是可选定位优化。预处理输出供外部 NPU 消费，仓库不包含完整的相机服务或 NPU 部署系统（`sw/` 为空）。

本地有明确可再生成的合成事件、512 条冒烟事件、720p/4K APS 镜像和既有 Golden。文档把 `frame/frame1` 的事件称为“真实相机数据”，部分现存事件文件的 SHA256 与清单的源文件 SHA256 一致；但原始 `data/frame*/format_info.txt`、采集配置、时间配对索引和六窗配套 APS 文件缺失，无法独立确认采集过程、公共数据集身份及相机配对关系。4K 目录也没有完整生成配置；图像内容看起来像照片不构成采集溯源证明。

没有找到必须下载的公开数据集名称和可核实下载地址。现有 CPU 算法复现可以直接使用仓库内文件，不需要购买相机或寻找未经确认的数据集。具体文件、格式、生成入口见 [02 的数据索引](02_项目目录结构与代码框架.md#数据索引)；真实执行命令、图片及逐元素结果见 [03](03_Python算法原理与复现.md)。

要区分“算法可运行”“与某份 Golden 一致”“RTL 仿真通过”“上板达标”和“相机到 NPU 端到端通过”。本次仅执行软件实验：原回归 9/9、切窗自检及生成器自检通过；两组既有事件 Golden 不一致，六窗 APS/LDR 缺失，外部 demo 检查跳过。历史文档中的性能及 PASS 仍属于历史报告，不能当作本次实测。

'''
    s=s.replace('## 1. 图像成像、LDR 与 HDR',insert+'## 1. 图像成像、LDR 与 HDR',1)
    s=s.replace('实际硬件使用倒数乘法与移位等方法降低除法代价；','当前 `q12_weight.sv` 的有效代码只有 B=28 倒数乘法，系数为 T=5000 时 879609302、T=10000 时 439804651，舍入项为 2^27；文件头仍有旧精确除法注释。03 对两档全部 15002 个 dt（含端点）检查表达式等价性。实际硬件使用倒数乘法与移位等方法降低除法代价；')
    s=s.replace('体素累加区用有符号 int32 保存，允许多个事件在同一节点叠加，并需要溢出检测/饱和处理。','体素累加区用有符号 int32 保存，允许多个事件在同一节点叠加，并需要溢出检测/饱和处理。注意原 Python 实际先用 int64 累加、最后 clip 为 int32；RTL `accum_engine` 每次更新调用 `sat_add32`。溢出后反极性抵消时两者可能不同，不能仅凭函数注释宣称所有输入逐位等价；03 给出反例。')
    s=s.replace('学习完整缩放应进一步对照 `rtl/ldr_path.sv` 与 `sim/tb_ldr_resize.sv`。','完整原 Python 路径已在 `model/gen_golden_from_events.py::resize3x3_area()` 实现，再调用 `ldr_prepare()`。精确式为 `((sum9+4)*1821)>>14`；本次穷举 0..2295，证实它在合法 UINT8 九点和范围内与 `(sum9+4)//9` 相同，与直接 `sum9//9` 不同。继续对照 `rtl/ldr_path.sv` 与 `sim/tb_ldr_resize.sv`。')
    s=s.replace('- [16. 参考资料与下一步阅读](#16-参考资料与下一步阅读)','- [本章总结](#本章总结)\n- [本章学习验收](#本章学习验收)\n- [下一阶段](#下一阶段)\n- [参考资料](#参考资料)')
    cut=s.index('## 16. 参考资料与下一步阅读'); old=s[cut:]
    refs=old[old.index('### 16.1'):old.index('### 16.3')]
    refs=refs.replace('### 16.1 工程资料（均为压缩包内实际相对路径）','### 工程资料（下表短路径相对于 graduation_project/）').replace('### 16.2 外部理论参考','### 外部理论参考（原笔记保留，未用于本次运行判据）')
    s=s[:cut]+'''## 本章总结

本章保留成像、事件表示、定点算法、FPGA/IP、PS/PL、总线与性能预算的理论框架。项目当前承担两路预处理；采集、配准及 HDR 网络推理是外部系统责任。需求、源码、既有数据清单和本次实测属于不同证据层次。

## 本章学习验收

- [ ] 能解释 DVS 与 APS 的互补信息，以及 IP 与 NPU 的边界。
- [ ] 能说清 Event2D、时间窗、ROI、Q12、Absmax 与 INT8 的关系。
- [ ] 能区分 AXI-Lite 控制、AXI 数据主口、DDR、DataMover、MIG 与 CDC。
- [ ] 能区分 v1/v2、当前实现与历史性能报告。
- [ ] 能解释当前数据哪些可再生成，哪些缺少采集溯源证据。

## 下一阶段

阅读 [02：项目目录结构与代码框架](02_项目目录结构与代码框架.md)，先找到数据、Python 入口、RTL 模块、TB 与构建脚本，再进入 03 的软件实验。04～07 尚未创建。

## 参考资料

'''+refs
    write(p,s)

RTL=[
('顶层与公共定义','efhi_preprocess_top.sv','efhi_preprocess_top','调度 CLEAR/EVT/SCANQUANT/LDR/DRAIN，连接各通路','AXI-Lite/AXI 数据、native UI','输出张量、状态、irq'),
('顶层与公共定义','efhi_preprocess_defs.svh','宏与寄存器定义','几何、位宽、模式和寄存器偏移','编译配置','全工程常量'),
('顶层与公共定义','efhi_arith_funcs.svh','算术函数 include','饱和加法和整数辅助','整数运算数','整数及溢出标志'),
('控制与状态管理','ctrl_regs_axi_lite.sv','ctrl_regs_axi_lite','寄存器、配置校验、状态和中断条件','AXI-Lite、阶段统计','配置、start/abort、回读'),
('DVS','evt_reader.sv','evt_reader','Event2D 拆包、时间/ROI/可选热点过滤；EVT_SEEK 可选','事件读流、窗口/ROI','局部 x/y、p、dt、统计'),
('DVS','q12_weight.sv','q12_weight','B28 倒数乘法生成左右节点及 Q12 权重','dt、K_Q、shift','bin_L、w_L/w_R'),
('DVS','accum_engine.sv','accum_engine','计算体素地址、读改写、每次更新饱和','事件、权重、scratch 读值','RMW 请求/写值、sat'),
('Absmax 与量化','absmax_quant.sv','absmax_quant','全局扫描求 M，再读体素量化输出','scratch 读流、元素数','M、INT8 输出流'),
('Absmax 与量化','quant_core.sv','quant_core','K38 倒数乘法加余数校正及两种舍入','V、M、k127、legacy','饱和 INT8'),
('APS','ldr_path.sv','ldr_path','整行读、3x3 缩放、ROI、BGR/RGB 重排','APS 读流、stride、flags','LDR UINT8 写流'),
('AXI 访存与仲裁','axi_master_mux_multi.sv','axi_master_mux_multi','多请求读写仲裁、队列与响应归属；可路由 native scratch','EV/APS/SC/SCAN/CLEAR/OUT 请求','AXI 或 native localbus'),
('AXI 访存与仲裁','axi_master_mux.sv','axi_master_mux','USE_MUX_SERIAL 回退串行通路','同类读写请求','串行 AXI 事务'),
('DataMover','dm_cmd.sv','dm_cmd_pack；dm_cmd_seq','72bit 命令打包、BTT 分段、4KB 截断','基址/字节总长','AXIS 命令、done'),
('DataMover','axi_datamover_mm2s.sv','axi_datamover_mm2s','厂商 axi_datamover_core 简化外壳','命令、AXI R','MM2S 数据/状态'),
('DataMover','axi_datamover_model.sv','axi_datamover_model','NATIVE_SIM 使用的手写仿真模型，不是厂商核','命令、AXI R','MM2S 数据/状态'),
('DDR、MIG 与 CDC','ui_async_bridge.sv','ui_async_bridge；ui_afifo','100MHz/300MHz 命令、写数据、读数据及完成 CDC；内部 u_eng','PL localbus','MIG native UI'),
('DDR、MIG 与 CDC','mig_ui_master.sv','mig_ui_master','命令/WDF 解耦、读返回配平、字节掩码','localbus 请求','MIG app_*；读流/commit'),
('DDR、MIG 与 CDC','axi4_to_mig_ui.sv','axi4_to_mig_ui','独立 AXI 到 MIG UI 桥；不是当前顶层 native 主链','AXI4','MIG app_*'),
('其他辅助','scratch_clear.sv','scratch_clear','按 scratch 字节范围清零','start/base/len','零写请求、done'),
('其他辅助','scratch_channel.sv','scratch_channel','独立 SCAN/CLEAR 通道；尚无 SC RMW，未在顶层实例化','SCAN/CLEAR 命令','localbus 读/零写流'),
('其他辅助','irq_bridge.sv','irq_bridge','独立 PS 门铃到 XDMA 用户中断桥，未在预处理顶层实例化','AXI-Lite 门铃、usr_irq_ack','usr_irq_req、诊断计数')]

TB={
'tb_abs_reqhold':('absmax_quant','内部 mock；ACK_LAT=0/2','读请求保持与延迟受理','收满 elem_count/8、done、RESULT=PASS'),
'tb_arith_core':('q12_weight/quant_core/算术函数','vectors/weight.hex、quant.hex、sat.hex（本包缺失）','权重、量化、饱和算术','fails=0；ARITH_CORE_ALL_PASS；端口仍须核对'),
'tb_axi_slv_selfcheck':('axi_slv_ram（验证设施）','TB 生成地址/数据','从机 burst、掩码与响应','SUMMARY fail=0'),
'tb_dm_cmd':('官方 dm256 DataMover','TB 72bit 命令','命令位域与真实 AXI 地址/长度','fail_n=0，无 fatal/timeout'),
'tb_dm_model':('axi_datamover_model','TB BTT=160/4096/100 等','burst、TKEEP、TLAST','fail_n=0，无超时'),
'tb_evt_seek':('evt_reader','TB 有序事件/DDR 读桩','EVT_SEEK 定位与边界','errors=0；5/5 PASS'),
'tb_ldr_resize':('ldr_path','小几何、4K 读桩；可选 sim4k APS','1:1、缩放、色序与边界','各 case 字节误差=0；真实 case 有门控'),
'tb_mig_official':('mig_ui_master + 官方 MIG 网表','地址/数据激励','与官方模型握手','[off] PASS，无超时'),
'tb_mig_ui_min':('mig_ui_master','简化 UI 并发读桩','最小复现 SCAN 死锁','收齐返回，无 $fatal'),
'tb_mig_ui_selfcheck':('axi4_to_mig_ui + ui_slv_ddr','单拍/4KB/跨512B/掩码激励','AXI 到 UI 桥读写','fail=0；ALL PASS'),
'tb_mux_multi_otstd':('axi_master_mux_multi','可多笔在飞从机桩','读 outstanding 与返回归属','fail=0；ALL PASS；在飞峰值检查'),
'tb_mux_selfcheck':('axi_master_mux_multi','内部 EV/SCAN/APS/RMW/OUT 激励','历史仲裁及 4KB 场景','pass/fail 计数，fail=0且无超时'),
'tb_mux_ui_clear':('axi_master_mux_multi + mig_ui_master','FF 预填、4KB 清零','native CLEAR 写入与配平','目标清零、外围不变、fail=0'),
'tb_mux_ui_sc':('axi_master_mux_multi + ui_async_bridge','固定 AXI 读值、掩码写桩','SC 写回 lane/strb/tag','相邻 FF 不变、fail=0'),
'tb_scratch_channel':('scratch_channel + ui_async_bridge','FF 预填，128拍 CLEAR/SCAN','独立通道配平','清零正确、last在128拍、fail=0'),
'tb_scratch_clear':('scratch_clear + axi_master_mux_multi','内部填充内存','零写范围、beats、busy/done','外围不变、beats=len/32、fail=0'),
'tb_smc_3si':('官方 SmartConnect + axi_bram_ctrl','三路递增读请求','三个 SI 实际完成','d0/d1/d2 达 NREQ；[smc] PASS'),
'tb_ui_bridge':('ui_async_bridge + ui_slv_ddr','1KB 写读与部分掩码','异步 CDC、返回/命令配平','逐字节一致、SUMMARY fail=0'),
'tb_ui_master_selfcheck':('mig_ui_master + ui_slv_ddr','单拍、4KB、跨行与掩码','UI 主控功能','按地址期望字节全部一致；ALL PASS'),
'tb_ui_master_stress':('mig_ui_master','随机地址/长度/掩码/反压；scoreboard','UI 主控压力','scoreboard误差0、SUMMARY fail=0'),
'tb_ui_mig_official':('mig_ui_master + 官方 MIG/DDR4','官方 DDR4 颗粒模型','native 命令/数据配对','SUMMARY fail=0；ALL PASS'),
'tb_ui_path':('absmax_quant/mux/UI bridge','UI 读模型及体素模式值','SCAN 少收32拍定位','ASKED/SEEN/收齐预期、无 TEST_FAIL'),
'tb_ui_conc':('absmax_quant/mux/UI bridge','UI 并发读模型','并发读路径配平','ASKED/SEEN/收齐预期、无 TEST_FAIL'),
'tb_vip_mem_probe':('官方 axi_vip_mem（验证设施）','memory model backdoor + AXI 读','确认预置/前台共享内存','探针期望值一致，不能只看编译成功'),
'tb_xsim_board':('efhi_axu15eg_top/system_wrapper/官方 PS VIP','外部事件/APS、官方 IP 库','原板级连接及 watchdog 诊断','观察完成/比较；模型历史限制，未签核'),
}
for n in ['tb_efhi_preprocess','tb_efhi_axiram','tb_efhi_vip']:
    TB[n]=('efhi_preprocess_top + '+('AXI RAM' if n!='tb_efhi_vip' else 'VIP/内存设施'),
           'GOLDEN_DIR 下 Event2D/APS；voxel/event/LDR Golden','三路端到端、状态/协议、可选 ping-pong','g_mism=0；E2E COMPARE: PASS；另核 ERROR_CODE/PC-ERR')
TB['tb_efhi_vipslv']=('efhi_preprocess_top + 官方 SLAVE VIP','VIP memory model 预填输入','官方协议验证/数据路径','检查完成、输出比较与 VIP 协议报告，部分检查非致命')
for n in ['tb_board_mig','tb_board_mig_full']:
    TB[n]=('IP wrapper + 官方 MIG 网表/模型','Golden 输入、生成的板级 IP','native scratch 板级连接；full 变体','核对实际完成与数据比较；需要外部网表，不以头注释当 PASS')
for n in ['tb_board_pl','tb_board_pl_xsim','tb_board_pl_xsim_smc']:
    TB[n]=('efhi_preprocess_ip_wrap + 官方总线 IP','事件/APS及官方 PS/VIP 模型','三主口及板级架构；xsim 变体以 VIP 替 PS','完成、数据比较、协议报告；proto_err_cnt 某些变体只告警')

TCL={
'package_ip':('封装 IP；创建 DataMover 子核','rtl/rtl/*.sv、scripts/rtl/wrapper.v、Vivado IP','scripts/ip_repo/efhi_preprocess_1.0'),
'create_project':('建 ZynqMP/SmartConnect/预处理 BD，按环境变量综合','已封装 component.xml、board/alinx_axu15eg/ps_config.tcl','scripts/vivado_proj/system.bd 与 runs'),
'add_dm_axim':('把 M_AXI_EV/M_AXI_APS 接入三 SI 数据总线','已有 t22 工程、更新后 IP wrapper','更新 BD 与地址段'),
'add_mig_pl_ddr':('把 PL DDR4/native UI 接入板级系统','已有 t22 工程、MIG/约束','MIG、时钟复位、BD 接线'),
'create_mig_ip':('独立创建 native MIG','板级 DDR 参数、Vivado DDR4 IP','ddr4_mig_ui IP'),
'gen_mig_example':('创建官方 MIG example','已生成 ddr4_0','example_design/官方 DDR 模型'),
'fix_bd_ui_ports':('修复/外引 native UI 端口','已有 BD/MIG','更新 BD'),
'gen_bd_wrapper':('生成 BD wrapper 与 OOC','已有 BD','system_wrapper/生成目标'),
'set_top':('设置手写板级顶层','缺失的 efhi_axu15eg_top.v、工程','顶层 source fileset'),
'elab_check':('RTL elaboration 检查','已有工程/IP/顶层','elaborated design/日志'),
'topcheck':('仅检查顶层综合展开','顶层与工程','端口/层次诊断'),
'run_synth':('运行工程综合及 OOC','已有工程与全部 IP','synth_1/DCP/报告'),
'run_synth_bit':('综合到实现及 bit','已有 t22 工程','实现报告与 bit'),
'run_impl':('布局布线并生成 bit','综合结果','impl_1/bit/报告'),
'run_impl_bit':('重跑实现生成 bit','t22 工程和综合','impl_1/bit'),
'create_impl_run':('从既有 synth 创建实现 run','已有 synth_1 DCP','实现 run'),
'rebuild_all':('失效 OOC/IP 后完整重建','已有工程/源码/IP','重建 synth/impl/bit'),
'diag_ip':('检查并刷新 IP','t22 工程','IP 诊断日志'),
'diag_timing':('定位时序关键路径','已实现 DCP','时序报告'),
'set_xdc_late':('设置约束加载顺序 LATE','既有工程/XDC','约束属性'),
'test_mig_native':('探测独立 MIG 属性支持','Vivado DDR4 IP','探测 IP 与日志'),
'dm_cmd_probe':('用 XSim 校验 DataMover 命令位域','真实 DataMover、tb_dm_cmd','xsim 日志'),
'probe_datamover':('生成探测 DataMover 配置/模板','Vivado axi_datamover v5.1','IP/.veo'),
'verify_dm_synth':('检查 DataMover 外壳 OOC 展开','wrapper/已打包 IP/工程','OOC 综合结果'),
'make_axi_vip':('生成板级控制/内存 VIP','Vivado AXI VIP','VIP IP/仿真目标'),
'export_bd_sim':('导出真实 BD 的 ModelSim 环境','已有工程/官方仿真库','export_simulation 目录'),
'export_mig_only':('仅导出 MIG 仿真','已生成 MIG','MIG ModelSim 环境'),
'regen_mig_sim':('尝试以 BFM 配置重建 MIG 仿真','已有 ddr4_0','仿真目标/诊断'),
'run_ui_mig_sim':('运行官方 MIG 与 DDR4 最小 TB','ddr4_mig_ui、example 模型、tb_ui_mig_official','XSim 工程/日志'),
'run_xsim_board':('运行官方 IP 板级 XSim','官方 IP、wrapper、tb_board_pl_xsim','XSim 仿真日志'),
'run_xsim_board_smc':('运行保留 SmartConnect 的 XSim','官方 IP、tb_board_pl_xsim_smc','XSim 仿真日志'),
'compile_modelsim_libs':('编译完整厂商仿真库','Vivado/ModelSim 安装','预编译库与映射'),
'compile_modelsim_libs_min':('编译最小厂商仿真库','Vivado/ModelSim 安装','精简库与映射'),
'build_t31v20':('在 Vivado2020.1 重建 t31','2022.2 导出 BD、PS3.3、厂商板级源','t31v20 工程/综合'),
'impl_t31v20':('t31v20 实现/bit/XSA','t31v20 综合结果','bit 与 XSA'),
'build_fan_v20':('含风扇输出的重建','t31v20/风扇端口','更新工程/bit'),
'add_fan_pin_v20':('添加 J10 风扇控制端口','t31v20 BD/约束','风扇端口与约束'),
'fix_fan_polarity':('改风扇常量极性','已有风扇 BD','常量值与 BD'),
'add_usb3_v20':('合入厂商 USB3 配置','factory_vivado2020.1 工程','USB3 BD 配置'),
'add_usb0_factory':('合入厂商 USB0 配置','factory 工程/t22','USB0 BD 配置'),
'bd_system_usb0':('导出的 system BD 重建脚本','对应版本 Vivado 与 IP catalog','USB0 版本 system.bd'),
'bd_expose_m00':('诊断外引数据主从总线','已有 BD','外引端口；曾导致地址段错误'),
'bd_expose_m00_fix':('修复外引造成的地址段问题','外引后的 BD','恢复 BD 地址/连接'),
'bd_probe_cmds':('列出可用 BD Tcl 命令','Vivado Tcl 解释器','命令诊断日志'),
'bd_regen':('重生成 BD 目标/顶层','绝对路径 t22 工程','system_wrapper/生成目标'),
}
for stem in ['export_xsa','export_xsa_t9','export_xsa_t30','export_xsa_t22_dbg','_exp_xsa']:
    TCL[stem]=('导出对应历史构建 XSA（含 bit）','匹配版本工程/bit；t9/t22/t30 各不相同','XSA 硬件交接包')

def build02():
    r=json.loads((BASE/'outputs/results.json').read_text(encoding='utf-8'))
    inventory=json.loads((BASE/'outputs/data_inventory.json').read_text(encoding='utf-8'))
    s='''# EventHDR-FPGA 学习笔记 02：项目目录结构与代码框架

> 定位：工程学习。先读 [01](01_EventHDR-FPGA_项目背景与理论基础.md)，本章回答“代码和数据在哪里、谁调用谁”。数学计算与实际运行见 [03](03_Python算法原理与复现.md)，硬件时序留给 04。
>
> 核查日期：2026-12-11；当前资料包原文件 467 个。统计来自递归扫描及源码，README 的“6 个 Python/19 篇 docs”等旧数字不直接沿用。

本章目标：定位第一组输入，识别 Python/RTL/TB/Tcl 的职责、连接和外部依赖；区分算法、实例层次与总线拓扑。

'''+roadmap(2)+'''## 目录

- [1. 实际目录](#1-实际目录)
- [2. 输入、Golden 与输出](#2-输入golden-与输出)
- [3. Python 文件和调用图](#3-python-文件和调用图)
- [4. RTL 功能地图与三类图](#4-rtl-功能地图与三类图)
- [5. 仿真与验证体系](#5-仿真与验证体系)
- [6. 构建脚本](#6-构建脚本)
- [7. 文档与版本](#7-文档与版本)
- [8. 工程协作和阅读顺序](#8-工程协作和阅读顺序)
- [本章总结](#本章总结)
- [本章学习验收](#本章学习验收)
- [下一阶段](#下一阶段)
- [参考资料](#参考资料)

## 1. 实际目录

```text
EventHDR-FPGA/
|-- graduation_project/       原始工程资料包，保持原状
|-- experiments/03_python/    本次学习脚本、输出、日志和图片
|-- web/                      已有辅助可视化网站，本次不修改
|-- 01_EventHDR-FPGA_项目背景与理论基础.md
|-- 02_项目目录结构与代码框架.md
`-- 03_Python算法原理与复现.md
```

'''+tree(ORIG)+'''
`model/rtl/sim/scripts` 是算法、硬件、验证、构建入口；`test_data` 保存输入和既有 Golden；`tools` 混有生成器、探针和历史修改脚本，不可整体执行。`sw/` 与 `ip_repo/` 当前为空，不能据目录名推断有完整 PS 应用或已封装 IP。`constraints` 有两份 XDC 及 `late_clock_groups.tcl`。

'''+tree(ORIG/'model')+'''
七个文件中 `gen_golden_real.py` 为 **0 B**，不能作为真实数据生成入口。

'''+tree(ORIG/'test_data')+'''
`out_golden` 是合成事件与五幅 APS/LDR 测试；`out_golden_small` 只有冒烟输入；`gold_4k*` 含 4K 输入和三份 Golden；`out_golden_real` 含六个窗口子目录，但实际每个输入是完整 frame/frame1 事件流，不能照旧 manifest 的切片条数读取。

```text
experiments/03_python/
|-- scripts/                 只读调用原模型、辅助实现、绘图及审计
|-- images/                  实际数组生成的 PNG
|-- outputs/                 独立生成结果、逐元素差异、清单
`-- logs/                    原入口 stdout/stderr、环境和保护校验
```

扫描明细见 [原文件清单](experiments/03_python/outputs/source_inventory.json)（含每文件 bytes/SHA256）与 [源码职责线索](experiments/03_python/outputs/source_map.json)（文本头、import、文件读取和路径依赖）。不展开缓存、Git 或网站内部目录。

## 2. 输入、Golden 与输出

### 数据来源与格式

合成事件由 `model/event2d_io.py::synth_events()` 生成；冒烟事件可由 `tools/gen_evt_small.py` 生成。APS720p 构造工具是 `tools/make_aps_frame.py`：把外部 BMP 放进中心 ROI，并复制对应外部 Golden；本包不含该工具所需原 BMP/交付包，不能将它称为合成相机采集。4K 文件缺少随附生成配置。`out_golden_real` 的 README/manifest 自称来自 `data/frame*/dvs_events.bin`，当前完整事件文件 hash 与 source 字段相符，采集与配对原始证据不足，详情见 03。

Event2D 为小端 16 B 结构：`x:<u2@0,y:<u2@2,p:u1@4,pad:3B@5,t:<u8@8`，时间单位 µs；padding 不参与算法。张量二进制不含头部，shape 必须由配置决定。Q12 是 `<i4` HWC，Event 是 `i1` HWC，APS/LDR 是 `u1` HWC；单字节类型没有端序差别。HEX 是 ASCII 128bit 小端记录/beat 的仿真镜像，不能当原始 bin 读取。

### 数据索引

下表逐文件列出实际 `test_data/` 重要数据及配置；大小是实测 **字节**，不是约数。路径均相对仓库根目录。

'''
    rows=[]
    for item in inventory:
        p=ROOT/item['path']; n=p.name; size=item['bytes']; parent=p.parent.name
        if 'events_event2d' in n and p.suffix=='.bin' or n=='evt_small_512.bin':
            fmt='Event2D LE'; shape=f'({size//16},) / struct16'; reader='event2d_io.read_records；TB DDR loader'; use='事件输入'
        elif n.startswith('aps_frame'):
            fmt='BGR888 HWC'; shape=('2160x3840x3' if size==24883200 else '720x1280x3' if size==2764800 else '待确认')+' / uint8'; reader='gen_from_events / ldr_prepare；TB'; use='APS 输入'
        elif n.startswith('voxel_'):
            fmt='Q12 LE HWC'; shape='600x800x5 / int32'; reader='np.fromfile(<i4)；TB compare'; use='scratch Golden'
        elif n.startswith('event_int8'):
            fmt='HWC'; shape='600x800x5 / int8'; reader='np.fromfile(i1)；TB compare'; use='Event Golden'
        elif n.startswith('ldr_'):
            fmt='RGB HWC'; shape='600x800x3 / uint8'; reader='np.fromfile(u1)；TB compare'; use='LDR Golden'
        elif p.suffix=='.hex':
            fmt='ASCII HEX'; shape='128bit/行；文本'; reader='TB $readmemh/工具'; use='仿真加载镜像'
        else:
            fmt='JSON' if p.suffix=='.json' else '文本'; shape='配置/统计/SHA清单，无数组 shape'; reader='json/文本；run_all.do 供 ModelSim'; use='配置/溯源/运行说明'
        source='原项目随包；采集/生成链待确认'
        if '/out_golden/' in item['path']:
            source='gen_golden seed0/n200000' if n.startswith(('event','voxel','manifest','SHA')) and p.suffix!='.hex' else 'APS构造/外部交付包线索；逐文件溯源待确认'
        if n=='evt_small_512.bin': source='gen_evt_small.py（可再生成校验）'
        if '/out_golden_small/' in item['path']: source='随包冒烟输入；事件可由 gen_evt_small 校验'
        if '/out_golden_real/' in item['path']: source='manifest声称 frame/frame1；清单过期，见03审计'
        rows.append([link(p,n),item['path'],fmt,shape,size,source,use,reader])
    s+=table(['数据文件','相对路径','格式/布局','Shape / Dtype','字节数','来源/生成线索','用途','读取程序'],rows)
    s+='''
完整 SHA256 见 [数据清单](experiments/03_python/outputs/data_inventory.json)。原始公共数据集名称、下载地址及授权信息均待确认；不把 `dataset/val/...` 这样的本地目录名猜成公共数据集。六窗 manifest 所列 APS/LDR 共 12 项不存在；这些“声明存在”的文件不列成实际数据。

### 第一组可直接运行的数据

先使用 `test_data/out_golden/events_event2d.bin`：3,200,000 B，200000条，`t0=0,T=10000`。它与现存 Q12/INT8 Golden 逐元素相同，适合第一组软件基线。APS 先加载同目录 `aps_frame_0000.bin`（720p，2764800 B）调用原 `ldr_prepare`；完整 resize 使用 `gold_4k/aps_frame_0000.bin`（24883200 B）。**不要用 4K 默认 CLI 直接解读 720p 文件。**

在仓库根目录 PowerShell：

```powershell
python -B graduation_project/model/gen_golden.py --out experiments/03_python/outputs/first_synth --n 200000 --seed 0 --T-us 10000
python -B graduation_project/tools/gen_evt_small.py experiments/03_python/outputs/evt_small_512.bin 512
```

第一条生成事件、Q12、INT8、manifest/SHA；不带 APS 参数就不会生成 LDR。无需改原输入；本次已执行的等价命令、APS 路径和逐元素表见 03。所有学习输出位于 `experiments/03_python/outputs/`，当前无本次 RTL 输出。

```mermaid
flowchart TD
  S[原 synth_events 或已存在 Event2D] --> I[输入 bin 与显式窗口参数]
  P[随包 APS 镜像] --> G[原 gen_from_events 或 ldr_prepare]
  I --> G
  G --> N[独立实验目录的新软件参考输出]
  B[保持原状的既有 Golden] --> C[逐元素比较与 hash 审计]
  N --> C
  I --> T[下一阶段 TB 加载到 DDR 模型]
  P --> T
  T --> R[RTL 结果与寄存器统计]
  N --> V[下一阶段比对]
  R --> V
```

新输出是被测结果；既有 Golden 是独立比较对象，不能覆盖后再证明自己一致。若旧 Golden 不可信，记录 FAIL 并冻结新输出的输入/config/hash，下一阶段先用已通过的合成集。

## 3. Python 文件和调用图

'''+table(['文件','功能','输入','输出','真实调用关系'],[
    [link(ORIG/'model/event2d_io.py'),'记录读写/打包、合成、ROI、searchsorted切窗','bin或并列数组','结构记录、坐标/极性/时间、切片','被所有生成器/模型入口及 slicer 使用'],
    [link(ORIG/'model/preprocess_ref.py'),'Q12体素、全局M、量化、布局和crop','数组/records','CHW voxel/int8、M、sat；HWC LDR','preprocess_one_window → unpack → voxel → quant；该入口不是生成器 CLI'],
    [link(ORIG/'model/window_slicer.py'),'PS写时切窗教学原型与自检','有序时间戳/边界','start/count或字节地址','slice_windows → eio.slice_by_trigger/grid；非顶层默认 seek 实现'],
    [link(ORIG/'model/regression.py'),'9个边界/口径用例','内部构造/合成数组','stdout及返回码','各case → ref函数；不比较外部Golden'],
    [link(ORIG/'model/gen_golden.py'),'合成数据 CLI / check_demo','n/seed/T、可选BMP','输入拷贝、Q12/INT8、可选LDR、清单','gen → eio.synth_events → ref；check_demo依赖外部目录'],
    [link(ORIG/'model/gen_golden_from_events.py'),'已有Event2D生成输出；4K APS缩放','events/t0/T、APS/stride/resize开关','三路张量及清单','gen_from_events → eio/read + ref；resize3x3_area → ldr_prepare'],
    [link(ORIG/'model/gen_golden_real.py'),'空文件，0B','无','无','没有函数或可用CLI'],
    ])+'''
```mermaid
flowchart TD
  A[gen_golden.py main] --> B[gen]
  B --> S[eio.synth_events / pack_records]
  D[gen_golden_from_events.py main] --> E[gen_from_events]
  E --> R[eio.read_records / unpack_records]
  S --> V[ref.events_to_voxel_q12]
  R --> V
  V --> Q[ref.quantize_int8]
  V --> L[ref.chw_to_hwc]
  Q --> L
  E --> AP[APS raw load / resize3x3_area]
  AP --> LP[ref.ldr_prepare]
  L --> W[write_bin / manifest / SHA256SUMS]
  LP --> W
  RG[regression.main 的 9 个用例] --> V
  RG --> Q
  WS[window_slicer.selftest] --> SL[eio.slice_by_trigger / slice_by_grid]
  WS --> IP[ip_side_filter]
```

两个生成入口是并列入口；regression 不调用 CLI，window_slicer 也不是 voxel 函数自动调用的前置过程。模型自己再次按窗口/ROI过滤，具体代码见 03。

## 4. RTL 功能地图与三类图

当前 `rtl/` 为 19 个 `.sv`、2 个 `.svh`，共 21 个 module 定义（`dm_cmd.sv` 与 `ui_async_bridge.sv` 各有两个）。按功能分组，避免把独立试验模块误画进顶层。

'''
    for group in dict.fromkeys(x[0] for x in RTL):
        s+=f'### {group}\n\n'+table(['RTL 文件','模块/定义','主要功能','输入','输出','所属通路'],[
            [link(ORIG/'rtl'/f),mod,fn,inp,out,group] for g,f,mod,fn,inp,out in RTL if g==group])+'\n'
    s+='''### 图一：实际实例层次

以下是源码实例树，省略端口；`g_eng` 默认四个累加实例。vendor MIG 在外部 BD，不在预处理顶层内部。

```text
efhi_preprocess_top
|-- u_ctrl: ctrl_regs_axi_lite
|-- u_clear: scratch_clear
|-- u_evt_reader: evt_reader
|-- u_q12: q12_weight
|-- g_eng[0..NUM_ENGINES-1].u_eng: accum_engine
|-- u_absmax_quant: absmax_quant
|   `-- g_q[0..7].u_q: quant_core
|-- u_ldr: ldr_path
|-- u_dm_ev_cmd / u_dm_aps_cmd: dm_cmd_seq
|   `-- u_pack: dm_cmd_pack
|-- u_dm_ev / u_dm_aps: axi_datamover_mm2s (综合)
|   `-- u_core: axi_datamover_core (厂商 IP，须生成)
|-- u_axi_mux: axi_master_mux_multi (默认) / axi_master_mux (USE_MUX_SERIAL)
|-- g_ui_chan (SCRATCH_NATIVE=1 才启用)
|   `-- u_mux_ui: axi_master_mux_multi(USE_NATIVE_PL=1)
`-- u_ui_mig: ui_async_bridge (顶层实例；非 native 时输入被门控)
    |-- u_cmd / u_wdata / u_rdata / u_cmt: ui_afifo
    `-- u_eng: mig_ui_master
```

**实例名以源码为准**：下面自动摘录顶层/子模块的实际 module-instance 对，避免把教学分组名当可访问层次路径。上树中含概念性分支标签，native 的实际 generate 名见摘录。

'''
    # Names can span multiple parameter lines; retain source-backed actual pairs.
    known=re.findall(r'^module\s+(\w+)', '\n'.join(p.read_text(encoding='utf-8') for p in (ORIG/'rtl').glob('*.sv')),re.M)+['axi_datamover_core']
    hierarchy=[]
    for filename in ['efhi_preprocess_top.sv','absmax_quant.sv','dm_cmd.sv','axi_datamover_mm2s.sv','ui_async_bridge.sv']:
        text=(ORIG/'rtl'/filename).read_text(encoding='utf-8')
        for match in re.finditer(r'^[ \t]*('+'|'.join(known)+r')\s*(?:#\s*\([\s\S]*?\)\s*)?(u_\w+)\s*\(',text,re.M):
            hierarchy.append([filename,str(text[:match.start()].count('\n')+1),match[1],match[2]])
    s+=table(['所在文件','源码行','被实例化模块','实例名'],hierarchy)
    s+='''
默认 `SCRATCH_NATIVE=0`；`NATIVE_SIM` 通常以 `axi_datamover_model` 替代厂商核，事件支路还有 `USE_REAL_DM` 选择。`irq_bridge`、`axi4_to_mig_ui`、`scratch_channel` 为独立模块，不是本顶层的必经层次。

### 图二：算法数据流

```mermaid
flowchart LR
  E[Event2D] --> ER[evt_reader 时间与 ROI]
  ER --> Q[q12_weight]
  Q --> A[accum_engine 与 scratch RMW]
  A --> S[scratch Q12]
  S --> M[absmax_quant 全局 M]
  M --> QC[quant_core INT8]
  P[APS BGR] --> LP[ldr_path 缩放与裁剪换色]
  QC --> O[Event HWC]
  LP --> L[LDR RGB HWC]
```

### 图三：总线拓扑

```mermaid
flowchart LR
  PS[PS M_AXI_HPM0_FPD] --> CTRL[控制 SmartConnect]
  CTRL --> REG[IP S_AXI AXI-Lite]
  IP[IP M_AXI 普通读写] --> SMC[数据 SmartConnect 三 SI]
  EV[IP 内事件 DataMover M_AXI_EV] --> SMC
  APS[IP 内 APS DataMover M_AXI_APS] --> SMC
  SMC --> HP[PS S_AXI_HP0_FPD]
  HP --> DDR[PS DDR 输入与输出]
  SC[可选 native scratch 请求] --> CDC[IP 内 ui_async_bridge]
  CDC --> MIG[IP 外 vendor MIG native UI]
  MIG --> PLDDR[PL DDR scratch]
```

`create_project.tcl` 建基础控制/数据连接，`add_dm_axim.tcl` 扩为三 SI，`add_mig_pl_ddr.tcl` 接 PL DDR。不能把三个主口误称为三个物理 DDR 控制器。默认 AXI 配置的 scratch 也在 PS DDR；native=1 才分流到 PL DDR。脚本头部旧 HPM0_LPD/位宽转换器示意不是当前有效连接。

## 5. 仿真与验证体系

`sim/` 有 40 个 `.sv`：34 个 `tb_*.sv` 和 6 个验证设施。下面逐 TB 说明用途和**源码判据**；本次全部 RTL 仿真均未执行，表中 PASS 文字是判定条件，不是实测通过。

'''+tree(ORIG/'sim', ['tb_efhi_preprocess.sv','tb_arith_core.sv','tb_ldr_resize.sv','tb_evt_seek.sv','tb_mux_selfcheck.sv','tb_ui_bridge.sv','axi_slv_ram.sv','ui_slv_ddr.sv'])+'''
上树只展开各验证层的代表入口，其余 TB 完整列于表。

'''+table(['Testbench','被测模块/系统','输入与参考','验证内容','源码通过标准（本次未执行）'],[
    [link(p),*TB[p.stem]] for p in sorted((ORIG/'sim').glob('tb_*.sv'))])+'''
六个设施：`axi_slv_ram.sv` 为 AXI DDR 行为模型；`ui_slv_ddr.sv` 为 MIG UI DDR 行为模型；`axi_protocol_checker_lite.sv` 检查轻量协议规则；`axi_arb_3to1.sv` 是仿真仲裁器；`efhi_funcsim_top.sv` 是功能仿真组合顶层；`smc_aps_wrap.sv` 是仿真 SmartConnect/APS 适配壳。它们不是六个额外通过用例。

主 TB 用 `$fopen` 将 Event2D、APS 加载到 DDR，再比较 scratch/Q12、Event、LDR 的字节。当前 `tb_efhi_preprocess` 已使用全帧 `WIN_IDX` 定窗（约 1367 行），**不会自动依据旧 manifest 的窗切片说明配置所有参数**。进入 04 前，要统一输入、WIN_IDX、宏、LDR_FRAME 和 Golden；不要直接复制过时 run_all.do。

## 6. 构建脚本

'''+tree(ORIG/'scripts',['package_ip.tcl','create_project.tcl','add_dm_axim.tcl','create_mig_ip.tcl','add_mig_pl_ddr.tcl','set_top.tcl','run_synth.tcl','run_impl.tcl','export_xsa.tcl','run_ui_mig_sim.tcl'])+'''
上树列主链，完整 Tcl 职责如下。依赖都是源码需要的环境/资产，当前不承诺可从整理包直接构建。

'''+table(['Tcl 脚本','功能','输入/依赖','预期生成结果（本次未执行）'],[
    [link(p),*TCL[p.stem]] for p in sorted((ORIG/'scripts').glob('*.tcl'))])+'''
此外 `round_run.ps1` 是历史轮次运行脚本，`resync_ip_sim.ps1` 同步 IP 仿真源；两者不是算法入口。`constraints/late_clock_groups.tcl` 设置晚加载时钟组，依赖真实网表时钟存在。

已核实的缺项/旧路径：`package_ip.tcl` 的 `$root/rtl/rtl` 实际不存在（当前是 `graduation_project/rtl`）；`scripts/rtl/efhi_preprocess_ip_wrap.v` 缺失；`create_project.tcl` 所需 `scripts/board/alinx_axu15eg/ps_config.tcl` 缺失；不少脚本仍引用 `D:/1.Project/.../fpga/vivado_proj_t22`、t9/t31 等外部工程。官方 MIG/DataMover/AXI VIP 网表、编译库、XSA/bit 也不随本包提供。原 `tools/run_real_suite_4k_all.py` **运行仿真而非生成原始 Golden**，还跳过两个历史已跑窗口，不能当作六窗新签核入口。

本次不修改这些脚本。05 需先恢复板级资产和统一路径，不能把“存在 Tcl”写成“已可一键生成 bitstream”。

## 7. 文档与版本

以 v2 文档判断需求，以当前 RTL/模型判断实现，以本次日志判断此次结果；各文档的历史测量不能混用。

'''
    desc={
    '00_毕设交付索引':'1：文件入口；部分数量和路径需以当前树校正',
    '19_Python测试数据与环境说明':'2：Python入门；旧3.8+/8项/真实数据未入库等描述过时，03给出现状',
    '需求基线与预算_v2':'3：2026-10-16需求优先级，15FPS/4K/IP resize/窗终点',
    '架构设计规格书':'4：总体模块设计；历史几何/需求受v2覆盖',
    'PS-PL接口规格':'5：数据格式/接口/所有权，部分旧方案',
    '顶层模块接口规格':'5：顶层信号/参数查阅',
    'PS软件接口说明_20261026':'6：PS配置流程及更正；不是本包完整可运行驱动',
    '窗口切分与定位方案':'6：顶部v2更正优先；正文包含旧PS切窗原型',
    '给软件_golden生成说明':'7：Golden口径与交付说明，结合实际缺项',
    '测试流程_软件侧_20261028':'7：delivery命名/软件配方',
    '验证与验收判据':'8：历史验收标准；需与当前TB核对',
    '主管评审规范_不变式清单':'8：握手、复位、归属等不变式',
    '交接说明_20261023':'9：阶段交接和历史问题',
    '整板ModelSim仿真_20261030':'9：厂商仿真库/板级模型限制',
    '板级仿真交接_20261102':'9：最新板级交接与更正，重点后部章节',
    '高吞吐微架构':'10：优化意图，不代表每个方案已接入顶层',
    '多未完成队列设计':'10：outstanding队列设计/历史施工记录',
    '优化落地计划与台账_20261023':'10：变更和优化状态',
    '资源评估与ldr缓冲修复':'10：资源预算与历史LDR缓冲缺陷',
    '带宽与时序预算':'10：预算假设，实际DDR流量受整行/对齐影响',
    }
    s+=table(['原项目 docs 文件','用途/版本/阅读顺序'],[[link(p),desc[p.stem]] for p in sorted((ORIG/'docs').glob('*.md'))])
    s+='''
```text
references/requirements/
|-- baseline_60e/
|   |-- README.md
|   `-- docs/                 历史需求、优化、接口与 Word 规格
`-- 预处理流程说明/
    |-- README.md
    |-- events2voxel.py
    |-- rehdr06_test_psnr_int8.cpp
    |-- EFHI2预处理系统IP实现与验证说明.docx
    `-- 梁硕周报与后续方案_20260927.docx
```

`baseline_60e` 为历史基线：其中 30FPS、PS缩放、PS切窗等需要按 v2 覆盖；`EFHI-03_预处理IP_设计文档_v3.docx` 提供 v2 系统方案。EFHI2 Word/周报用于理解旧 EVT3 解码及 gamma 方案，不能证明当前 EFHI-03 已含这些模块。历史 `events2voxel.py` 是浮点算法来源；C++ 是外部 NPU/PSNR/SSIM 部署测试，引用缺失的 `dataset/val/{LDR,event,HDR}/9c`、模型和 NPU 环境。它们不是 `model/regression.py` 的自动依赖。

原 Word 共六份，本次只提取文本辅助核查，未修改；提取物在实验 logs/source_*.txt。历史 `真实数据吞吐与4K_resize方案.md` 声称的相机/性能依据包括缺失的 format_info 和旧日志，因此本次只引用其设计背景。

## 8. 工程协作和阅读顺序

### 开发与验证流程

```mermaid
flowchart TD
  REQ[v2需求与数值约定] --> PY[CPU执行原Python模型]
  REQ --> RTL[人工编写SystemVerilog]
  PY --> GOLD[软件参考数据与配置/hash]
  RTL --> SIM[TB与DDR/厂商IP模型]
  GOLD --> COMP[逐元素比较及协议/状态检查]
  SIM --> COMP
  COMP --> BUILD[补齐资产后Vivado封装/综合/实现]
  BUILD --> BOARD[板级PS配置与DDR缓存管理]
  BOARD --> EXT[相机采集与NPU外部系统联调]
```

Python 经 CPython/NumPy 在 CPU 上执行；没有 Python 自动转 RTL 的工具链。RTL 综合后才成为 PL 电路，控制、访存、CDC 等硬件职责也不会由一次 NumPy 调用自动生成。

### 实际应用系统数据流

```mermaid
flowchart TD
  CAM[外部DVS/APS采集与配准] --> PS[PS解码/配对/准备输入DDR]
  PS --> CONF[配置物理地址/全帧条数/WINDOW_END/FLAGS]
  CONF --> IP[PL预处理IP]
  MEM[DDR Event2D与APS输入] --> IP
  IP <--> SCR[Q12 scratch 默认PS DDR 可选PL DDR]
  IP --> EVT[Event INT8 HWC]
  IP --> LDR[LDR UINT8 RGB HWC]
  EVT --> OUT[PS DDR输出缓冲]
  LDR --> OUT
  IP --> IRQ[状态/完成中断]
  IRQ --> CPU[PS确认并维护缓存]
  OUT --> NPU[外部NPU HDR重建]
  CPU --> NPU
```

这张图表示系统责任，不意味着本包已经带有可运行的相机服务、PS驱动与NPU网络。Python只提供离线参考。

推荐阅读：`event2d_io.py`（03 §3/§5）→ `window_slicer.py`（§5，先区分旧PS原型）→ `preprocess_ref.py`（§6/§7/§9）→ `gen_golden_from_events.py`（§8/§10）→ `regression.py` 与实测差异表（§10/§13）→ `efhi_preprocess_defs.svh` 和顶层模块表 → 对应 TB → 构建依赖。

## 本章总结

已将工程分为原始算法/硬件/验证/构建、输入和既有基线、独立学习产物三部分。表格与三类连接图可用于从某个算法或数据反查实际源码。软件复现入口可用；完整 Vivado/板级环境仍有外部资产缺项。

## 本章学习验收

- [ ] 能按相对路径找到第一组 DVS/APS 输入，核对字节数与布局。
- [ ] 能解释七个 Python 文件的入口、调用与空文件状态。
- [ ] 能区分 RTL 实例层次、算法流与总线拓扑。
- [ ] 能选出对应算法/协议/板级 TB，并指出所需参考数据。
- [ ] 能说明 native/AXI、仿真模型/厂商核和 v1/v2 的区别。
- [ ] 能指出构建所缺 wrapper、板级配置与厂商 IP，而不盲跑历史修改脚本。

## 下一阶段

进入 [03：Python算法原理与复现](03_Python算法原理与复现.md)，执行原模型、解释中间数组并读懂本次 PASS/FAIL。后续 `04_RTL模块原理与功能仿真.md` 尚未创建，本章不提前给出 Vivado 仿真操作。

## 参考资料

- [原 README](graduation_project/README.md)、[v2 需求](graduation_project/docs/需求基线与预算_v2.md)、[原 Python 环境说明](graduation_project/docs/19_Python测试数据与环境说明.md)。
- [model 原源码](graduation_project/model/preprocess_ref.py)、[顶层 RTL](graduation_project/rtl/efhi_preprocess_top.sv)、[主 TB](graduation_project/sim/tb_efhi_preprocess.sv)、[工程构建入口](graduation_project/scripts/create_project.tcl)。
- [本次结果](experiments/03_python/outputs/results.json)、[数据实测清单](experiments/03_python/outputs/data_inventory.json)、[全部原文件字节数和 SHA256](experiments/03_python/outputs/source_inventory.json)。
'''
    write(ROOT/NAMES[1],s)

if __name__=='__main__':
    update01()
    build02()
    print('Updated 01 and 02')
