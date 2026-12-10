# 复用资产与 RTL 风格约定

来源：对工作区 `d:/1.Project/3DGS/` 的系统排查（code-explorer，medium 彻底度）。
结论：工作区存在**两套可复用资产** —— 自研 3DGS RTL 工程 `GaussIP_DDR_D/`（及其派生副本）与总线基础设施库 `20260915smart_run/`。

---

## 1 可复用资产清单

### 1.1 AXI4 主口（数据面）

| 资产 | 路径 | 可复用点 |
| --- | --- | --- |
| **多未完成写主口** | `GaussIP_DDR_D/LocPreprocess/src/PreprocessAXIWrapper.sv` | `MAX_OUTSTANDING_WRITES=16`、`issued_writes` 计数 + `write_can_issue` 门控；AW/W/B 双 FSM |
| **4 KB 边界自动截断读主口** | `GaussIP_DDR_D/Project2DIP/src/Project2DAXIWrapper.sv` | `elems_to_4kb = (13'h1000 - addr[11:0])>>6`；INCR 动态长度 + 预取 |
| 只读主口模板 | `GaussIP_DDR_D/QuantUnit/src/AXIDataFetch.sv` | `S_IDLE/S_ADDR/S_READ/S_CLEANUP` 读 FSM |
| 只写主口模板 | `GaussIP_DDR_D/OIP/src/WriteBack.sv` | INCR、`MAX_BURST_COUNT=256` 顺序多突发 |
| データ打包/位宽转换 | `Project2DIP/src/FIFOA2AXIS.sv`、`src/Data2Chip.sv` | 打包后送 AXI |
| 总线库（含未完成计数） | `20260915smart_run/smart_run/logical/axi/{axi_fifo.v, axi_slave128.v, axi_interconnect128.v, wid_for_axi4.v}` | 多未完成缓冲 FIFO、互连、AXI-Lite slave（端口命名体系不同，注意适配） |

> **缺口**：全工作区**未找到支持“多未完成读”的独立 AXI 读主机**（现有读均为单未完成或预取式）。

### 1.2 寄存器 / 控制面

| 资产 | 路径 | 可复用点 |
| --- | --- | --- |
| APB 寄存器文件（45×32 bit） | `GaussIP_DDR_D/GaussCore/src/apb_slave.sv`（副本：`20260915/GaussRender_2022_2/src/rtl/apb_slave.sv`） | `reg_files[0:44]` 按 `paddr[7:2]` 索引；**改写为 AXI4-Lite 握手即可** |
| AXI4-Lite 从口模板（Xilinx 生成） | `XC7Z045/XC7Z045/18_ps_pl_bram/.../pl_bram_rd_v1_0_S00_AXI.v` | 标准 `s_axi_*` 状态机模板 |
| AXI4-Lite ↔ APB 桥 | `mipi_test_ddr128_0713_zhw/.../MIPI_HW_axi_apb_bridge_0_0.v` | BD 中 `axi_apb_cfg`/`axi_apb_gpc` 用法 |

> **现状**：工程控制面是 **APB + AXI2APB 桥**，没有手写 AXI4-Lite 从口。新 IP 可选择
> ①沿用 APB（与现有生态一致，需加桥）或 ②手写 AXI4-Lite（参考上表 Xilinx 模板）。

### 1.3 DDR / 时钟 / CDC

| 资产 | 路径 | 可复用点 |
| --- | --- | --- |
| PS7 HP + interconnect 范式 | `project_7045/rebuild_2018/bd_connections.tcl` | `S_AXI_HP0 ↔ axi_protocol_convert ↔ M_AXI`；DDR 直连 PS7；双时钟 FCLK0/1 |
| DDR 读写参考 BD | `XC7Z045/.../19_pl_rw_ddr/`、`.../20_axi_dma_loop/` | PS7 DDR 访问范式 |
| 异步 FIFO（独立时钟） | `Gauss2DFIFOA` IP + `GaussIP_DDR_D/LocPreprocess/src/InputFIFOWrapper.sv` | 数据跨时钟 |
| CDC 单脉冲同步 | `GaussIP_DDR_D/pulse_fast2slow/src/pulse_fast2slow.sv` | 控制脉冲跨域 |
| **ping-pong FIFO** | `GaussIP_DDR_D/Project2DIP/src/Gauss2DFIFOPP.sv` | 双缓冲切换思路（对应 scratch ping-pong） |

### 1.4 定点 / 流水线风格

| 资产 | 路径 |
| --- | --- |
| Q 格式转换 | `Project2DIP/src/FP32_TRANS_2Q14.sv`、`Q2_14_TRANS_FP32.sv`、`FP32_TRANS_FIX12.sv` |
| 流水线/处理核心 | `Project2DIP/src/Project2DCore.sv`、`sh_cal_unit.sv`、`OIP/src/ImageProcess.sv`、`LocPreprocess/src/Preprocess.sv`、`QuantUnit/src/QuantCore.sv` |
| 加载器 / 搬运 | `OIP/src/DataLoader.sv`、`Project2DIP/src/Gauss2DLoader.sv` |

---

## 2 需新建清单（工作区内不存在）

1. **多未完成 AXI4 读主机**（关键：scratch 随机读改写依赖它隐藏 DDR 延迟）
2. **手写 AXI4-Lite 从口**（若决定不用 APB 桥）
3. **读写合并 / 冲突转发 / 多累加引擎数据通路**
4. **MIG / AXI SmartConnect 用法**（当前 DDR 全走 PS7 HP 口 + interconnect）

---

## 3 RTL 风格约定（新代码必须遵守）

| 项 | 约定 |
| --- | --- |
| 文件后缀 | 手写 HDL 用 `.sv`；生成/库件用 `.v` |
| 端口风格 | **扁平端口，不使用 SystemVerilog interface / modport**（全库 0 处匹配） |
| 命名 | 模块名 PascalCase（`PreprocessAXIWrapper`、`AXIDataFetch`）；信号小写下划线 |
| AXI 端口 | 统一前缀 `m_axi_*` / `s_axi_*`（派生：`tx_m_axi_*`） |
| 时钟/复位 | `clk` + **低有效 `reset_n`** |
| FSM | `localparam S_xxx` + `state` / `state_next`；读写子状态 `s_read` / `s_write` |
| 时序模板 | `always @(posedge clk or negedge reset_n)`、`always_comb`、`generate`/`genvar` |
| 注释 | 中文 |
| 顶层集成 | 控制面（APB/AXI-Lite slave）+ 若干 `*AXIWrapper`（数据面）+ RAM/DSP IP，经 BD（PS7 + interconnect + proc_sys_reset）互联 |

---

## 4 对本设计的映射

| 本设计模块 | 借鉴对象 |
| --- | --- |
| `evt_reader` / `axi_master_mux`（顺序读） | `Project2DAXIWrapper.sv`（4 KB 截断）+ `AXIDataFetch.sv`（读 FSM） |
| scratch 读改写 | `PreprocessAXIWrapper.sv`（多未完成写）+ **新建多未完成读** |
| 输出写 | `WriteBack.sv` |
| `ctrl_regs` | `apb_slave.sv` 改写为 AXI4-Lite，或沿用 APB + 桥 |
| scratch ping-pong | `Gauss2DFIFOPP.sv` 思路 + 双基址寄存器 |
| 跨时钟 | `Gauss2DFIFOA` + `pulse_fast2slow.sv` |
| 定点算术 | `FP32_TRANS_FIX12.sv` 等 Q 格式写法 |

> 结论：**AXI 主口与寄存器面有现成风格可抄；多未完成“读”与“合并/冲突转发数据通路”需新建**。
> 因此 `rtl/` 骨架应以“读 FSM + 多未完成写样式 + 新建读改写仲裁”为主线组织。
