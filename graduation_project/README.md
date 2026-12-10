# EFHI-03 DVS 事件相机 FPGA 预处理 IP —— 毕设资料整理包（AXU15EG 可跑通）

> 本包内容整理自原工程 `d:\1.Project\3DGS\DVS_camera\efhi_opt_ai`，未新增原创设计，未撰写方法论或思路。仅提供现有资料的目录整理与索引。

---

## 一、工程概览（客观信息）

| 项目 | 内容 |
|------|------|
| 目标板 | Alinx **AXU15EG**（XCZU15EG-ffvb1156-2-i，Zynq UltraScale+ MPSoC） |
| 核心功能 | DVS 事件体素化累加 + Q12 量化 + APS 4K→720P 缩放，三路输出 |
| 主时钟 | 100 MHz（PL）；MIG UI 300 MHz（PL DDR4 native） |
| 语言 | SystemVerilog（RTL）+ Tcl（Vivado）+ Python（参考模型） |
| 仿真 | ModelSim / Vivado XSIM |
| 基线 commit | `79ca378d`（分支 `opt/wip-ai`） |

---

## 二、目录结构

```
graduation_project/
├── README.md               # 本文件：目录整理与索引
├── docs/                   # 原工程设计/验证/评审资料（19 篇）
├── model/                  # Python 参考模型（6 文件）
├── rtl/                    # RTL 源码（21 文件，可直接综合）
├── sim/                    # ModelSim 仿真 TB（40 个 .sv）
├── test_data/              # 测试数据与 golden（out_golden / out_golden_small）
├── sw/                     # PS 侧软件示例（原 sw_example）
├── scripts/                # Vivado 构建 Tcl 脚本（原 fpga/）
├── constraints/            # AXU15EG 约束文件（原 fpga/constraints）
└── ip_repo/                # IP 打包产出目录（原 fpga/ip_repo）
```

---

## 三、docs/：现有资料列表（19 篇）

| 文件 | 原工程路径 |
|------|------------|
| `00_毕设交付索引.md` | 本包新建索引 |
| `19_Python测试数据与环境说明.md` | 本包新建索引 |
| `架构设计规格书.md` | `docs/架构设计规格书.md` |
| `顶层模块接口规格.md` | `docs/顶层模块接口规格.md` |
| `验证与验收判据.md` | `docs/验证与验收判据.md` |
| `优化落地计划与台账_20261023.md` | `docs/优化落地计划与台账_20261023.md` |
| `高吞吐微架构.md` | `docs/高吞吐微架构.md` |
| `多未完成队列设计.md` | `docs/多未完成队列设计.md` |
| `整板ModelSim仿真_20261030.md` | `docs/整板ModelSim仿真_20261030.md` |
| `板级仿真交接_20261102.md` | `docs/板级仿真交接_20261102.md` |
| `交接说明_20261023.md` | `docs/交接说明_20261023.md` |
| `资源评估与ldr缓冲修复.md` | `docs/资源评估与ldr缓冲修复.md` |
| `带宽与时序预算.md` | `docs/带宽与时序预算.md` |
| `窗口切分与定位方案.md` | `docs/窗口切分与定位方案.md` |
| `主管评审规范_不变式清单.md` | `docs/主管评审规范_不变式清单.md` |
| `PS-PL接口规格.md` | `docs/PS-PL接口规格.md` |
| `PS软件接口说明_20261026.md` | `docs/PS软件接口说明_20261026.md` |
| `测试流程_软件侧_20261028.md` | `docs/测试流程_软件侧_20261028.md` |
| `给软件_golden生成说明.md` | `docs/给软件_golden生成说明.md` |
| `需求基线与预算_v2.md` | `docs/需求基线与预算_v2.md` |

---

## 四、rtl/：RTL 源码（21 文件，源自 `rtl/rtl/`）

`absmax_quant.sv`、`accum_engine.sv`、`axi_datamover_mm2s.sv`、`axi_datamover_model.sv`、`axi_master_mux.sv`、`axi_master_mux_multi.sv`、`axi4_to_mig_ui.sv`、`ctrl_regs_axi_lite.sv`、`dm_cmd.sv`、`efhi_arith_funcs.svh`、`efhi_preprocess_defs.svh`、`efhi_preprocess_top.sv`、`evt_reader.sv`、`irq_bridge.sv`、`ldr_path.sv`、`mig_ui_master.sv`、`q12_weight.sv`、`quant_core.sv`、`scratch_channel.sv`、`scratch_clear.sv`、`ui_async_bridge.sv`

---

## 五、sim/：仿真 TB（40 个 .sv，源自 `rtl/tb/`）

`axi_arb_3to1.sv`、`axi_protocol_checker_lite.sv`、`axi_slv_ram.sv`、`efhi_funcsim_top.sv`、`smc_aps_wrap.sv`、`tb_abs_reqhold.sv`、`tb_arith_core.sv`、`tb_axi_slv_selfcheck.sv`、`tb_board_mig.sv`、`tb_board_mig_full.sv`、`tb_board_pl.sv`、`tb_board_pl_xsim.sv`、`tb_board_pl_xsim_smc.sv`、`tb_dm_cmd.sv`、`tb_dm_model.sv`、`tb_efhi_axiram.sv`、`tb_efhi_preprocess.sv`、`tb_efhi_vip.sv`、`tb_efhi_vipslv.sv`、`tb_evt_seek.sv`、`tb_ldr_resize.sv`、`tb_mig_official.sv`、`tb_mig_ui_min.sv`、`tb_mig_ui_selfcheck.sv`、`tb_mux_multi_otstd.sv`、`tb_mux_selfcheck.sv`、`tb_mux_ui_clear.sv`、`tb_mux_ui_sc.sv`、`tb_scratch_channel.sv`、`tb_scratch_clear.sv`、`tb_smc_3si.sv`、`tb_ui_bridge.sv`、`tb_ui_conc.sv`、`tb_ui_master_selfcheck.sv`、`tb_ui_master_stress.sv`、`tb_ui_mig_official.sv`、`tb_ui_path.sv`、`tb_vip_mem_probe.sv`、`tb_xsim_board.sv`、`ui_slv_ddr.sv`

---

## 六、model/：Python 参考模型（6 文件，源自 `model/`）

`event2d_io.py`、`gen_golden.py`、`gen_golden_from_events.py`、`gen_golden_real.py`、`preprocess_ref.py`、`regression.py`、`window_slicer.py`

---

## 七、test_data/：测试数据与 golden

- `test_data/out_golden/`：合成 golden（20 万事件，T=10ms，seed=0），含 `events_event2d.bin`、`voxel_q12_hwc.bin`、`event_int8_hwc.bin`、`manifest.json`、`SHA256SUMS` 等
- `test_data/out_golden_small/`：冒烟 golden（极小），含 `events_event2d.bin`、`aps_frame_0000.bin`

---

## 八、快速开始（原有脚本命令，客观）

### 8.1 行为级仿真（ModelSim）
```powershell
cd d:\1.Project\3DGS\DVS_camera\efhi_opt_ai\fpga\modesim\modelsim
.\run_sim.bat
```
端到端 TB：`tb_efhi_preprocess.sv`；MUX 独立自测：`tb_axi_mux_selfcheck.sv`。

### 8.2 Vivado 综合 + 上板（AXU15EG）
```powershell
cd d:\1.Project\3DGS\DVS_camera\efhi_opt_ai\fpga
vivado -mode batch -source create_project.tcl
vivado -mode batch -source run_synth.tcl
vivado -mode batch -source run_impl.tcl
```

### 8.3 RTL 同步到仿真（改 RTL 后必做）
```powershell
d:\1.Project\3DGS\DVS_camera\efhi_opt_ai\fpga\resync_ip_sim.ps1
```

---

## 九、注意事项（原有约束）

- 本包只做资料整理，未对 RTL 做新的功能修改。
- 改动前请先阅读 `docs/主管评审规范_不变式清单.md` 中的不变式（TB 端口同步、ping-pong 双面语义、写归属等），避免破坏既有签核。
- 仿真默认 `SCRATCH_NATIVE=0`（全走 AXI，DDR 行为模型，无需真实 MIG）；上板 AXU15EG 设 `SCRATCH_NATIVE=1`（SC/SCAN/CLEAR 走 PL DDR MIG native UI）。
- 新增寄存器必须加复位，否则仿真可能出 X 污染（历史缺陷：`absmax_quant.iss_cnt` 漏复位曾致 `RDATA_X` Fatal）。
- `efhi_preprocess_ip_wrap.v` 为 Verilog 壳，SV 顶层通过 IP Packager 打包；改 RTL 后需重新 `package_ip.tcl`。

---

**来源工程**：`d:\1.Project\3DGS\DVS_camera\efhi_opt_ai`  
**基线 commit**：`79ca378d`（`opt/wip-ai`）
