# 资源评估与 `ldr_path` 行缓冲修复

> 日期：2026-10-13（阶段一：1:1 裁剪）｜ **2026-10-16 追加 §8（阶段二：v2 4K resize 缓冲根治）**
> 器件：**Zynq UltraScale+ ZU15EG（`xczu15eg-ffvb1156-2-e`, -2 速度等级）**
> 工具：Vivado 2022.2 ｜ 模式：`synth_design -mode out_of_context`（无 IO/时钟约束，只评估内部逻辑）
> 脚本：`synth/synth_top.tcl` ｜ 报告：`synth/util.rpt`、`util_hier.rpt`（阶段二控制台全文 `synth/synth_100m_v3.log`）

---

## 1 结论摘要

| 指标 | 修复前 | 修复后 | 变化 |
| --- | --- | --- | --- |
| **CLB LUTs** | **350,417（102.68%）✗ 超容** | **100,733（≈29.5%）✓** | **−71%** |
| **`ldr_path` 占用** | **283,375（占全设计 81%）** | **33,665** | **−88%** |
| CLB Registers | 37,885（5.55%） | 37,716（5.53%） | — |
| CARRY8 | 8,898（20.86%） | 8,898（20.86%） | — |
| Block RAM Tile | 0 / 744 | 0 / 744 | 缓冲仅 4 Kbit，LUTRAM 更合适 |
| DSPs | 4 / 3,528 | 4 / 3,528 | — |
| **综合耗时** | **约 25 分钟** | **< 5 分钟** | **−80%** |

**修复前该设计在 ZU15EG 上无法实现（LUT 超容量 2.68%）；修复后可上板（余量 70%）。**

> ⚠ **本节（§1–§7）是 2026-10-13 阶段（1:1 裁剪口径）的记录**，其 `Block RAM Tile = 0` 的结论**已作废**：
> v2 引入 4K→720P 3×3 面积平均后缓冲扩到 7 个数组，随之暴露**第二条独立判据**（异步复位敏感性），
> 数组一度全部落成触发器（351,873 FF）。**当前口径与实测见 §8（2026-10-16）**。

---

## 2 根因：行缓冲被综合成「32 个 4096:1 组合 mux」

### 2.1 原始实现（`ldr_path.sv`）

```systemverilog
logic [7:0] srcbuf [0:4095];          // 源行缓冲（3840 B），注释期望 BRAM
...
// 输出 beat 组装：一次性并行读 32 个字节
for (int j = 0; j < BEAT_BYTES; j++) begin
  p = src_off + 25'(j);
  c = p % 3;
  wdata_c[j*8 +: 8] = srcbuf[p - c + (25'd2 - 25'(c))];   // 32 字节并行索引读
end
```

Vivado 的 BRAM/LUTRAM/SRL 推断规则都要求**简单读口**；32 个字节通道并行索引读会被放弃推断，退化为组合 mux 树。综合报告三零印证：`Block RAM Tile = 0`、`LUTRAMs = 0`、`SRLs = 0`。

**数字吻合验证**：
```
单个 4096:1 mux ≈ 4095 × 2 LUT ≈ 8K LUT
× 32 个字节通道 ≈ 262K LUT        ← 实测 283,375 LUT ✓
```

并且 **CLB Registers 仅 5.55% 而 LUT 爆表** —— 这是"纯组合巨型逻辑"的典型特征。

### 2.2 为什么缓冲本身不能省

`src_off = roi_x0 × 3 + wbeat × 32 = 720 + wbeat × 32`，而 **720 不是 32 的倍数**（`720 % 32 = 16`），
所以每个输出 beat **恒定跨 2~3 个源 beat**，必须缓冲拼接（AXI 读地址又要 32B 对齐）。

---

## 3 修复：改成 AXI beat 粒度 + 3-beat 窗口

```systemverilog
// ① 存储粒度：8 位 × 4096  →  AXI beat 粒度 × 128（32B × 128 = 4096 B ≥ 3840 B）
logic [DATA_W-1:0] srcbuf [0:127];

// ② 写入：逐字节跨步写  →  整 beat 一次入队
srcbuf[rbeat[6:0]] <= rd_data;

// ③ 读取：32 个独立 4096:1 mux  →  3-beat 窗口 + 字节切片
wire [24:0]         src_off   = 25'(roi_x0) * 25'd3 + 25'(wbeat) * 25'd32;
wire [6:0]          base_beat = 7'(src_off >> 5);
wire [3*DATA_W-1:0] win3      = {srcbuf[base_beat+2], srcbuf[base_beat+1], srcbuf[base_beat]};
...
off = q - {base_beat, 5'b0};                   // 窗口内偏移
wdata_c[j*8 +: 8] = win3[off*8 +: 8];
```

**窗口大小为什么是 3 个 beat 就够**：
- `src_off & 31 = 720 & 31 = 16`（恒定，因为 `32×wbeat` 不影响低 5 位）
- 字节镜像使 `q ≤ p + 2`，故 `off ≤ 16 + 31 + 2 = 49 < 96`（3 beat = 96 字节）✓
- 索引上界：`base_beat ≤ 3088>>5 = 96`，`96 + 2 = 98 < 128` ✓

**保序/换序语义不变**：BGR↔RGB 是"像素内首尾字节交换"，用绝对位置算相位（`c = p % 3`，镜像位置 `p - c + (2 - c)`）—— 与 32 与 3 不同余的事实无关，逻辑等价。

---

## 4 功能验证（改动后零回归）

**主 TB 全量 200k 事件 + LDR 5 帧（交付包 BMP）**：

| 帧 | ERROR_CODE | voxel_q12 | event_int8 | ldr_u8 | 协议 |
| --- | --- | --- | --- | --- | --- |
| 0000 | 0 | PASS | PASS | PASS | CLEAN |
| 0001 | 0 | PASS | PASS | PASS | CLEAN |
| 0002 | 0 | PASS | PASS | PASS | CLEAN |
| 0003 | 0 | PASS | PASS | PASS | CLEAN |
| 0004 | 0 | PASS | PASS | PASS | CLEAN |

**性能与改动前逐项一致**：
```
evt=1,669,744  scan=1,059,380  ldr=392,101  total=3,121,225  （改动前 ldr=392,100，差 1 拍可忽略）
ACCEPTED=104,303   ABSMAX=10236
```

---

## 5 剩余优化空间（非阻塞）

修复后的分层占用：

| 模块 | LUT | 占比 |
| --- | --- | --- |
| `absmax_quant`（含量化除法） | **55,566** | **55%** |
| `ldr_path` | 33,665 | 33% |
| `efhi_preprocess_top` 自身 | 4,832 | 5% |
| `ctrl_regs_axi_lite` | 2,450 | 2% |
| `q12_weight` | 2,263 | 2% |
| `axi_master_mux_multi` | 1,687 | 2% |
| `accum_engine` ×4 | 957 | 1% |
| `evt_reader` | 460 | 0.5% |

**下一步可选**：`absmax_quant` 的量化除法 `127V/M`（每元素一次 × 120 万）按
`efhi_arith_funcs.svh` 注释换成**流水除法器**或倒数迭代，可继续下压；但 29.5% 已在可用范围。

> 另注：`q12_weight` 的精确除法只占 **2,263 LUT**（`T` 为常量、`dt` 仅 14 位，优化良好），
> 说明"组合除法器"并非本次超容的主因 —— **实测推翻了原先的直觉判断**。

---

## 6 复现方法

```powershell
cd d:\1.Project\3DGS\DVS_camera\fpga_preprocess_ip

# 综合 + 资源报告（out_of_context，无 IO 约束）
D:\SoftWare_Install\Xilinx\Vivado\2022.2\bin\vivado.bat -mode batch `
  -source synth/synth_top.tcl -log synth/vivado.log -journal synth/vivado.jou

# 查看资源
Select-String synth/util.rpt -Pattern 'CLB LUTs|CLB Registers|CARRY8|Block RAM|DSPs'
# 分层占用（定位热点模块）
Get-Content synth/util_hier.rpt | Select-String 'Total LUTs'

# 功能回归（5 帧 LDR 逐字节）
cd msim
foreach ($f in '0000','0001','0002','0003','0004') {
  vsim -c -do run.do work.tb_efhi_preprocess +GOLDEN_DIR=../out_golden +LDR_FRAME=$f +MAX_CYCLES=60000000
}
```

`synth/synth_top.tcl` 支持用环境变量 `SYNTH_DEFINE` 切换编译宏（如 `USE_MUX_MULTI` 综合多未完成版）。

---

## 7 教训

1. **大数组不等于 BRAM** —— 只有"读口形态简单"才会被推断；**并行宽读是推断杀手**。
2. **分层报告是定位资源热点的第一手段** —— 总量超容时，`util.rpt` 只告诉你"超了"，`util_hier.rpt` 才告诉你"谁超了"。
3. **直觉可能错**（本次"组合除法器是主因"的直觉被实测否定），**先测再改**。
4. **资源评估要进回归** —— 功能全绿的实现也可能完全不可实现（本次即如此）。

---

## 8 阶段二（v2 4K resize）：缓冲扩容后"数组落成触发器"的二次复发与根治（2026-10-16）

### 8.1 现象

4K→720P **3×3 面积平均**（`FLAGS[2] = RESIZE3X3`）引入 3 行 × 偶/奇 = **6 个 resize 行缓冲**
（`rb0e/rb0o/rb1e/rb1o/rb2e/rb2o[0:191]`，各 192×256 bit）+ 1:1 的 `srcbuf_s[0:127]`。
100 MHz 综合**时序通过**（WNS +0.825 ns、0 失败端点），但日志给出：

```
WARNING: [Synth 8-4767] Trying to implement RAM 'rb0e_reg' in registers.
Reason is one or more of the following :
    1: RAM is sensitive to asynchronous reset signal. this RTL style is not supported.
RAM "rb0e_reg" dissolved into registers          ← 7 个数组全部落成触发器
```

⇒ **CLB Registers 351,873（51.55%）**（其中 327,680 bit = 7 个数组）、LUT 135,308（39.65%）、**Block RAM = 0**。

### 8.2 根因：与 §2 完全不同的**第二条独立判据**

| # | 判据 | §2 阶段 | §8 阶段 |
| --- | --- | --- | --- |
| ① | **读口形态**（简单口才能推断） | 原实现 32 字节并行组合读 ✗ → 已修 ✓ | 6 数组拆分后每数组恰好 1 读口 ✓ |
| ② | **异步复位敏感性** | —（原数组不在复位进程内） | 数组写在 `always_ff @(posedge clk or negedge reset_n)` 内，**即使复位分支不给数组赋初值**，综合仍判"RAM is sensitive to asynchronous reset signal" ✗ |
| ③ | **BRAM 要求读数寄存输出** | 组合读 ⇒ 退化为 LUTRAM/寄存器 | 组合读（`win3` / `rz_win`）✗ |

三者缺一不可 ⇒ **只把数组拆成 6 个独立数组（每数组 2 口）并不足以推断 BRAM**（v2 首版即栽在此）。

### 8.3 修法（两步）

| 步 | 改动（`rtl/rtl/ldr_path.sv`） | 作用 |
| --- | --- | --- |
| (a) | 7 个数组的**写**与**读**全部搬进**独立、无复位**的 `always_ff @(posedge clk)` | 消除判据 ② |
| (b) | 读路径加**一级寄存输出**：读址寄存器 `ra_s` / `ra_e,ra_o` + 数据寄存器 `q_s0..2` / `q0e,q0o,q1e,q1o,q2e,q2o` | 满足判据 ③ |

**预取策略（节拍不变的关键）**：处理列 `col` / beat `n` 时，读址已指向 `col+1` / `beat n+1`
⇒ resize 仍是 **1 列/拍**、1:1 仍是 **1 beat/2 拍**，`T_LDR` 逐拍不变。
配套：相位位 `rz_lb[0]` 延迟一拍为 `rz_lb0_d`（与寄存数据对齐后仅做**数据级** mux，端口级仍每数组 1 读）；
`rz_pick` 的字节偏移仍由**当前列**算出（预取的是地址，数据与偏移同列 ✓）；
`S_R3_RD_REQ` 用 `rz_ge_c0/rz_go_c0` 单独给"列 0"的址（该状态内 `col` 尚未生效）。

### 8.4 结果（同一脚本、同一环境变量）

```powershell
$env:SYNTH_FREQ='100'; $env:SYNTH_DEFINE='SYNTH_KQ_ONLY'
D:\SoftWare_Install\Xilinx\Vivado\2022.2\bin\vivado.bat -mode batch -source synth/synth_top.tcl `
  -log synth/vivado_100m_v3.log -journal synth/vivado_100m_v3.jou
# 控制台全文：synth/synth_100m_v3.log；报告：synth/{util,util_hier,timing,timing_paths,ram}.rpt
```

| 指标 | 修复前（`02eb4cb`） | 修复后 | 变化 |
| --- | --- | --- | --- |
| 综合错误 / 严重警告 | 0 / 0 | **0 / 0** | — |
| CLB LUTs | 135,308（39.65%） | **27,030（7.92%）** | **−80%** |
| CLB Registers | 351,873（51.55%） | **24,220（3.55%）** | **−93%** |
| **Block RAM Tile** | **0 / 744** | **36 / 744（4.84%）** | 7 个数组全部进 BRAM ✓ |
| URAM / LUTRAM | 0 / 0 | 0 / 0 | — |
| DSPs | 74 | 74 | — |
| **WNS / 失败端点** | **+0.825 ns / 0** | **+0.825 ns / 0**（时序端点 361,283 → 34,542） | 时序不变 ✓ |
| `synth_design` 耗时 | — | ≈ **1 分 46 秒**（触发器阵列消失后大幅加快） | — |

**36 块的构成**：6 个 resize 数组各 192×256 bit，宽 256 bit 按 **72 bit/块**打包 ⇒ **4 块/数组 = 24 块**；
`srcbuf_s`（1:1 路径，3 个读口）被**复制 3 份**，每份 4 块 ⇒ **12 块**（`ram.rpt` 中 `srcbuf_s_reg_{1,2,3}_{0..3}`）。

> 原估"≈9~12 块"是按**总位数**折算的（3×11520 B + 3840 B ≈ 276 Kbit / 36 Kbit ≈ 8 块），
> **未计入** 72 bit 位宽粒度与多读口复制这两个实际约束。若要压到 9~12 块，必须把读口宽度降到
> 72 bit 以下（变成多拍读写）—— 会破坏"1 列/拍"的节拍，**本次以节拍与功能优先，接受 36 块（占器件 4.84%，无实现压力）**。

### 8.5 功能回归（改动后零回归，逐位相同）

| 档 | 命令 / 判据 | 实测 |
| --- | --- | --- |
| D 单元 | `python tools/run_matrix.py D` | `tb_ldr_resize` **9/9** · `tb_evt_seek` **5/5** ✓ |
| A 主套件（720P，**不带** `TB_APS4K`） | `run_matrix.py A` | **25.84 ms · PASS=3 · MISMATCH=0 · ACC=104303 · DROP=95697**（R7B1 33.58 / R1B31 56.83）— 与修复前**逐位相同** ✓ |
| C 真实 4K 窗（`+TB_APS4K +EVT_SEEK`）6 窗 | `run_matrix.py C` | 6 窗 `voxel/event/ldr` 三条**逐字节 PASS**、ACC 逐一吻合；evt 拍数 789423/788637/552414/625657/624626/441804、整窗 26.60/26.59/24.23/24.96/24.95/23.12 ms — 与修复前**逐位相同** ✓ |

### 8.6 阶段二的教训

1. **"数组拆口"不是全部** —— 数组写在哪类进程里同样致命：**异步复位进程 ⇒ 一律不推断**（即使不复位数组）。
   推推断失败时**必须读日志里的 `Reason is one or more of the following`**，不能只看 `8-4767` 的标题。
2. **BRAM 的两个硬前提**：① 存储不接异步复位；② 读数据寄存输出。两者都要在 RTL 结构上满足。
3. **寄存读必然引入 1 拍延迟** —— 用"预取下一列/下一 beat"把延迟藏在流水里，可做到**节拍与逐字节结果完全不变**；
   相位/顺序类信息（此处 `rz_lb[0]`）必须**同步延迟**对齐。
4. **位宽粒度决定块数**：总位数只是下界；256 bit 宽数组受 72 bit/块约束，4 块是最小值。
