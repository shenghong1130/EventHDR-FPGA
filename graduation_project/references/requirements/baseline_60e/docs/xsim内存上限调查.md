# xsim（Vivado 2022.2）内存上限调查记录

> 起因：把 Xilinx AXI VIP 接入本 IP 的 xsim 流程后，仿真跑约 1 M 拍必然失败。
> 结论：**与流程步骤无关，是「VIP 协议检查器 + 本 DUT」组合下的运行期内存增长撞上 xsim 内部 ~64 MB 配额**。
> 该限制**无法规避**（VIP 检查器为供应商预编译代码），故 xsim+VIP 仅用于短跑协议冒烟。

## 1. 现象（失败原文）

```
Memory request of  1056768 bytes could not be fulfilled.
Total memory consumed so far :63581740 bytes
run: Time (s): ... Memory (MB): peak = 239.473 ; gain = 0.000
# Host memory: 33752 MB
```

- 失败请求恒为 **1,056,768 B (~1 MB)**，发生在仿真**运行中**（`[tb] START issued` 之后），不是 time 0
- **7 次不同配置的失败点在一个区间内漂移**（62.7–64.9 MB），**不是严格的容量线**：

| 运行 | 已消耗 | +1,056,768 |
| --- | --- | --- |
| #1 | 63,066,620 | 64,122,388 |
| #2 | 63,155,356 | 64,212,124 |
| #3 | 63,472,700 | 64,529,468 |
| #4 | 63,639,644 | 64,696,412 |
| #5 | 63,581,740 | 64,638,508 |
| #6 | 63,887,804 | 64,944,572 |
| #7 | **62,734,236** | **63,791,004**（未跨过 64 M） |

> #7 说明「刚好越过 64,000,000 B」的假设**不成立**。更符合数据的解释是：某个运行期内存池（容量约 64 MB 量级）在**碎片化**后无法再提供 **1 MB 连续块**——故失败点漂移。
- **崩溃与「跑了多久」相关**（同一快照、同一负载）：**8 ms（80 万拍）不崩**；12 ms（`-R`）与 20 ms（分段 `run`）**都崩** → 不是 `-R`/run-all 特有
- 宿主内存 33 GB 空闲、进程峰值仅 240–320 MB → **不是物理内存不足**
- 退出时 xsim 自报 `Simulation Memory Usage: 319184 KB (Peak)`（8 ms 运行）——与崩溃信息的 62.7 MB **不是同一个指标**
- 该限制只约束「**运行期分配**」：编译期静态数组不计入（见实验 1–3）

## 2. 排除实验矩阵（脚本在 `vip/memtest/`）

| # | 实验 | 变量 | 结果 |
| --- | --- | --- | --- |
| 1 | `st4/st16/st32` | module 级静态数组 4 / 16 / 32 MB | **PASS** |
| 2 | `au16` | `automatic` 函数内 16 MB 数组 | **PASS** → 排除「栈」假设 |
| 3 | `mul2…mul5` | 累积静态 32 / 48 / 64 / **80 MB** | **PASS** |
| 4 | `c2_vipopt` | 32 MB + **VIP 流程完整选项**（`--debug typical --relax --mt auto` + `-L uvm/xilinx_vip/axi_vip_v1_1_13…`） | **PASS** → 排除编译/精化选项 |
| 5 | 干净目录重跑 | 目录残留 / `.wdb` / `.wcfg` | 仍崩 → 排除波形与残留 |
| 6 | `--ignore_coverage` | SystemVerilog functional coverage | 仍崩（且 VIP 源码无 `covergroup`）→ 排除覆盖率 |
| 7 | `run_stress.ps1` | 冒烟 TB + VIP，**20 万笔 burst / 80 万 beat** | **PASS**（peak 239 MB，无增长）→ **排除「VIP 按事务/beat 记账」** |
| 8 | `run_dynidx.ps1` | 16 MB 数组 + 运行期随机基址逐字节访问（1280 万次字节操作） | **PASS** → 排除「动态索引大数组访问」 |
| 9 | `run_dutonly.ps1` | **不带 VIP**，xsim 跑主 TB（我们的 RTL+TB）至 57 万 beat / 7.1 万 AR | **PASS，协议 CLEAN** → 排除「我们的 TB/RTL 在 xsim 下的固有开销」 |

> 结论组合：**单独 VIP 没问题、单独我们的 TB 没问题、两者组合才崩** → 定位在 VIP 协议检查器（`axi_vip_axi4pc.sv`）与本 DUT 行为组合下的运行期内存增长。具体内部机制在供应商预编译代码内，**未定位、不可修改**。

## 3. 处置

| 用途 | 工具 | 状态 |
| --- | --- | --- |
| 功能回归（全量 200k 事件 + LDR 5 帧 + 逐字节比对） | ModelSim | ✅ 完整可跑 |
| 协议合规（全量） | `rtl/tb/axi_protocol_checker_lite.sv`（纯 SV 被动 monitor） | ✅ CLEAN |
| 协议合规（第三方背书） | xsim + Xilinx AXI VIP | ⚠️ **仅短跑冒烟**（< ~1 M 拍） |

**VIP 的价值已兑现**：接入期间抓到并修复 2 个真实协议 bug（WSTRB 字节通道对齐 A3.4.3、SC 4KB 跨界 A3.4.1），并在此次 SC 2-beat 优化中由轻量检查器的「burst 不跨 4KB」规则兜底。

## 3b. 版本对比：2018.3 **不能**规避（实测）

用 Vivado 2018.3（`axi_vip_v1_1_4` + 预编译 UVM，`vip/gen_axi_vip_2018.tcl` 重新生成 wrapper）复跑同一套 E2E：

| 配置 | 2022.2 | 2018.3 |
| --- | --- | --- |
| **无 VIP** 主 TB（57 万 beat / 7.1 万 AR） | ✅ 正常、协议 CLEAN | ✅ **正常**（同进度 `ar_cnt=71027 / beat_cnt_tb=573412`，协议 CLEAN，9 s） |
| **+ VIP** 主 TB（同负载） | ❌ `Memory request of 1056768 bytes could not be fulfilled`（33 s 崩） | ❌ **同位置**内核 `FATAL_ERROR`（141 s 崩，无内存明细） |

- 两者都死在 `[tb] START issued` 之后，**症状不同（分配失败 vs 内核异常）但位置一致**
- 2018.3 撑得更久（141 s vs 33 s）——可能是仿真速度/VIP 修订版差异，也可能是配额不同，**未进一步定位**
- **结论：换版本无法规避**；这是「Xilinx VIP + 本 DUT」组合的固有问题

## 4. 复现方法

```powershell
# 排除项实验（静态数组 / automatic / 累积 / VIP 选项）
powershell -ExecutionPolicy Bypass -File vip/memtest/run_memtest.ps1
powershell -ExecutionPolicy Bypass -File vip/memtest/run_memtest2.ps1
powershell -ExecutionPolicy Bypass -File vip/memtest/run_optcompare.ps1

# VIP 事务量实验（80 万 beat 无增长）
powershell -ExecutionPolicy Bypass -File vip/smoke/run_stress.ps1 -Ns 20000,200000

# 无 VIP 主 TB（xsim 可跑至 57 万 beat，协议 CLEAN）
powershell -ExecutionPolicy Bypass -File vip/memtest/run_dutonly.ps1 -Cycles 1200000

# 版本对比（2018.3：先建 wrapper，再跑两个对照）
D:\SoftWare_Install\vivado2018.3\Vivado\2018.3\bin\vivado.bat -mode batch -source vip/gen_axi_vip_2018.tcl
powershell -ExecutionPolicy Bypass -File vip/run_vip_2018.ps1            # VIP 版（崩，同位置）
powershell -ExecutionPolicy Bypass -File vip/memtest/run_dutonly_2018.ps1 # 无 VIP（正常）
```

## 3c. 关键：集成方式曾**违反 VIP 官方用法**（已修正，但崩溃依旧）

官方 example（`data/ip/xilinx/axi_vip_v1_1/ttcl/exdes_tb_sv.ttcl`）要求的**完整三步**：

```systemverilog
import axi_vip_pkg::*;
import <ip>_pkg::*;                                        // ① 必须 import 包
pt_agent = new("passthrough vip agent", DUT.<vip>.inst.IF); // ② 必须 new 出 agent（PASS_THROUGH 用 *_passthrough_t）
pt_agent.start_monitor();                                   //    并 start_monitor()
pt_agent.monitor.item_collected_port.get(tr);               // ③ 必须**消费** monitor 收集的事务
```

> 官方注释直接写明：「Method to find the hierarchy path of AXI VIP is to run simulation **without agents being newed**」——
> 我们日志里那条 `XilinxAXIVIP: Found at Path: ...` **正是"没 new agent"这个调试状态**，而非正常使用状态。

**三组实测（同一 20 ms / 200 万拍负载，`tb_efhi_vip.sv`）**：

| 集成方式 | 崩溃时 `Total memory consumed` |
| --- | --- |
| ① 仅实例化 RTL wrapper（**违反官方用法**） | 62.7 MB |
| ② ＋agent、`start_monitor()`（缺消费） | **540 MB**（监控 FIFO 堆积，增长最快） |
| ③ ＋agent、`start_monitor()`、**消费事务**（**官方完整用法**） | **150 MB** |

**结论**：
1. 我们最初的集成**确实不符合官方用法**（缺 ②③）——这是真实的方法缺陷，已在 `tb_efhi_vip.sv` 中**永久修正**（保留 agent + monitor + 复用句柄的消费循环，不改数值语义）
2. **但按官方完整用法补齐后仍然崩溃**（150 MB）→ 说明崩溃**不只是"用法错"能解释的**，VIP 本身在本 DUT 上仍存在运行期内存增长
3. 三组失败点（62.7 / 540 / 150 MB）互不相同 → 再次否定"固定配额/固定容量线"的任何说法

## 3d. 判别实验：**写路径触发、读路径不触发**（结论未定，勿采信为"IP bug"）

> ⚠️ **重要修正**：本节最初的结论是"`size=2` 窄写 + 部分 WSTRB lane 触发"，**该结论已被后续对照推翻**——见下表 NARROW=4。
> 目前只能说"**写路径触发、读路径不触发**"，且**未能排除是激励/假从设备模型的问题**。

| 模式 | 激励合法性 | 结果 |
| --- | --- | --- |
| 全宽 4-beat 读 | 合法 | **完成**（20 万笔） |
| 4B 窄读 | 合法 | **完成**（40 万笔） |
| 4B 窄写（lane 与地址**严格对齐**） | 合法（A3.4.3） | **崩**（14.41 MB） |
| 4B 窄写 + WSTRB 全 0 | 合法（no-op 写） | **崩**（14.41 MB） |
| **32B 全宽写** | 合法 | **崩**（14.87 MB） |

**为什么不能据此判定为 VIP 的 bug**：单 beat 写是 AXI 上最普遍的操作，若 VIP 在写上必崩，业界早已普遍遇到——
更合理的解释是**我们的写激励或假从设备模型仍存在不寻常之处**，尚未排查完。

**待排查清单**（下次继续时从这里开始）：

1. 假从设备 `tb_axi_vip_smoke` 的**写通道不检查 `awlen`**（只靠 `wlast` 收尾）、`bready` 恒 1（复位期间亦为高，违反 Xilinx `BREADY_RESET` 检查）
2. 写测试的**地址高度重复**（仅 8 个地址 0x100–0x11C 循环），而读测试用 64 个地址
3. 纯写流（无读写交错）与真实 DUT 的读写混合场景差异大
4. 逐笔之间的 AW/W/B 时序（本 TB 在 B 握手当拍即发下一笔 AW，未留间隙）

**产品侧结论（不受本节影响）**：本 IP 的可靠性证据来自 **ModelSim 全量回归（逐字节）+ 轻量协议检查器（CLEAN）**，
两者均不依赖 VIP。

## 3e. 架构对比：我们的 TB **不是官方骨架**（方案 A 进行中）

官方 example design 文件头明确其架构：

```
// The example design consists of one AXI VIP in master mode,
// one AXI VIP in passthrough mode, and one AXI VIP in slave mode.
// Please refer <Name>_mst_stimulus.sv for usage of Master VIP generating stimulus
// Please refer <Name>_mem_stimulus.sv for usage of Slave VIP agent (with memory model respond)
```

| 端 | 官方 example | 我们的 `tb_axi_vip_smoke` / `tb_efhi_vip` |
| --- | --- | --- |
| 激励源 | **master VIP**（agent API 发事务） | ❌ 手搓信号级假 master |
| 透传 | passthrough VIP | passthrough VIP ✓ |
| 响应端 | **slave VIP**（带 memory model） | ❌ **手搓假 slave**（`awlen` 不检查、`bready` 恒高等） |

**两端自制、只有中间是官方 VIP —— 这是当前最大的嫌疑**（"读不崩、写就崩"正指向响应端在写路径上的不规范）。

### 方案 A 进展

- ✅ 已生成第二个 VIP：**`vip/axi_vip_mem`**（`INTERFACE_MODE=SLAVE`，包内类型 `axi_vip_mem_slv_t`，用法 `*.start_slave()`）；
  生成脚本 `vip/gen_axi_vip_mem.tcl`
- ⏳ 待做（3 步）：
  1. 冒烟 TB 用 `axi_vip_mem` 实例替换手搓假 slave（其 `s_axi_*` 接原 `v_*` 信号）
  2. 提供**读数据响应**（参考 `data/ip/xilinx/axi_vip_v1_1/ttcl/exdes_memory_tb_sv.ttcl`）；
     若不提供，读数据为 X → 会被 PC 判 `AXI4_ERRS_RDATA_X`（A3.2.2）致命
  3. 重跑同一组对照（读/写各 40 万笔）：
     - **不再崩** ⇒ 坐实根因在手搓假 slave（我们的 TB 问题，非 VIP bug，也非 IP bug）
     - **仍崩** ⇒ 此时才可归因 VIP 侧

## 3f. 方案 A 结果：换成**官方 SLAVE VIP** 后仍崩（但失败点后移 80 倍）

用 `vip/axi_vip_mem`（`INTERFACE_MODE=SLAVE`，包内 `axi_vip_mem_slv_mem_t` + `start_slave()`，自带 memory）
替换手搓假 slave，新建专用 TB `vip/smoke/tb_vip_slvmem.sv`：

```
假 master（信号级）→ passthrough VIP（axi_vip_slv）→ SLAVE VIP（axi_vip_mem，带 memory）
```

| 响应端 | 写测试（40 万笔） | 失败点 |
| --- | --- | --- |
| **手搓假 slave**（`tb_axi_vip_smoke`） | 崩 | 14.4 MB |
| **官方 SLAVE VIP**（`tb_vip_slvmem`） | **仍崩** | **1.09 GB** / **1.20 GB**（窄写/全宽写） |
| 读测试（两种模式下） | 完成 | — |

**结论**：

1. **手搓假 slave 不是根因**——它只是让崩溃**提前约 80 倍**发生（14.4 MB vs 1.1 GB）；
   根因在 VIP 侧，**写路径**触发（读路径两种配置都通过）
2. 这同时说明：我此前 TB 里手搓的响应端**确实不规范**（会显著放大问题），但**不是问题本身**
3. `1.1 GB / 1.2 GB` 这两个失败点**仍无法用"容量上限"解释**（宿主 33 GB 空闲），
   结合 14.4 MB 的极端案例，**最一致的解释仍是「VIP 内部内存管理被破坏/异常分配」**，具体机制在预编译代码内

**更有说服力的最小复现（可提 Xilinx WebCase）**：全部用官方 VIP 组件，一条命令：

```powershell
powershell -ExecutionPolicy Bypass -File vip/smoke/run_slvmem.ps1
```

**产品侧结论（不变）**：本 IP 的可靠性证据来自 ModelSim 全量回归（三张量逐字节）+ 轻量协议检查器（全量 CLEAN），
均不依赖 VIP；VIP 继续仅用于短跑冒烟。

## 3g. 日志里没有更多信息；但两个数字**自相矛盾**，指向"分配器异常"而非"内存不足"

`xsim.log`（xsim 自己写的日志）与重定向的 stdout **内容完全一致**，没有额外信息；
那句 `Please review the simulation log (xsim.log) for details` 是**自指**（xsim.log 就是它本身）。

但日志里两个数字对不上：

```
Memory request of  1056768 bytes could not be fulfilled.
Total memory consumed so far :1094838560 bytes      ← 声称"已消耗 1.09 GB"
run: ... Memory (MB): peak = 239.457 ; gain = 0.000  ← 进程峰值只有 239 MB
```

| 运行 | `Total memory consumed` | 进程峰值 (peak) |
| --- | --- | --- |
| 手搓假 slave（窄写） | 14.4 MB | 239 MB |
| 官方 SLAVE VIP（窄写） | **1.09 GB** | **239 MB** |
| 官方 SLAVE VIP（全宽写） | **1.20 GB** | **250 MB** |

**推论**：

1. `Total memory consumed so far` **不是"当前占用内存"**，而是**累计分配量**（含已释放）——
   否则 1.09 GB 的占用不可能对应 239 MB 的进程峰值
2. 因此**崩溃不是"内存耗尽"**（进程只用 239 MB，宿主 33 GB 空闲），而是
   **某次固定大小（1,056,768 B）的分配失败** → **分配器元数据被破坏/状态异常**（堆损坏特征）
3. 这也解释了为什么"失败点"在不同配置下差异巨大（14.4 MB / 62.7 MB / 150 MB / 540 MB / 1.09 GB）：
   它是**累计分配量**，取决于跑了多少事务/分配了多少次，而非"撞上某个容量线"
4. 失败请求**恒为 1,056,768 B**（7 组运行完全相同）→ 是**同一条代码路径**在申请同一个固定大小的缓冲

**综合结论**：VIP 内部（写路径相关）存在**内存管理缺陷**（越界写/重复释放导致分配器异常），
而非资源不足；具体代码在预编译库内，只有原厂可改。

## 3h. 【当前最重要】激励源仍是自制的 —— 官方 API 默认就是 4 字节窄写

用户反馈"AXI VIP 用过很多次都没问题"，这与"VIP 在此必崩"矛盾，必须认真对待。

**已找到官方 BFM API**（`xilinx_vip/hdl/axi_vip_pkg.sv:11779`）：

```systemverilog
protected virtual task AXI4_WRITE_BURST_BLOCKING(
  input xil_axi_uint   id  = 0,
  input xil_axi_ulong  addr = 0,
  input xil_axi_len_t  len = 0,
  input xil_axi_size_t size = XIL_AXI_SIZE_4BYTE,   // ← 官方默认 4 字节窄写
  ...
  input bit [8*4096-1:0] data = 'h0, output xil_axi_resp_t resp);
```

**推论：4 字节窄写是官方标准用法** —— 若 VIP 在该模式下必崩，业界早已普遍遇到。
→ **说明我们的 TB 仍存在不标准之处**，且**激励源至今仍是手写信号级 master**（唯一的自制环节）：

| 角色 | 官方 example | 我们的 TB |
| --- | --- | --- |
| 激励源 | **MASTER VIP**（`AXI4_WRITE_BURST` / `wr_driver`） | ❌ **仍为手写信号级假 master** |
| 透传 | passthrough VIP | ✅ 已用 |
| 响应端 | SLAVE VIP | ✅ 已用（§3f） |

**下一步（收敛路径）**：搭"全 VIP 三链"`MASTER VIP → PASS-THROUGH VIP → SLAVE VIP`，用 `AXI4_WRITE_BURST` 发激励：
- 不崩 ⇒ **坐实是手写激励的问题**（VIP 无辜，与用户经验一致）
- 仍崩 ⇒ 才有依据归因 VIP

**已就绪**：三个 VIP 均已生成（`vip/axi_vip_slv`=passthrough、`vip/axi_vip_mem`=SLAVE、`vip/axi_vip_mst`=MASTER），
生成脚本 `vip/gen_axi_vip{,_mem,_mst}.tcl`。

## 3i. **根因定位：PASS-THROUGH 模式**（决定性对照，2026-10-13）

全部使用**官方 VIP 组件 + 官方 BFM API**（`AXI4_WRITE_BURST`，默认 4 字节窄写），只切换"是否含 passthrough"：

| 拓扑 | 激励 | 结果 |
| --- | --- | --- |
| **MASTER VIP → PASS-THROUGH VIP → SLAVE VIP**（`tb_vip_chain.sv`） | 2 万笔写 | **崩**，`Total consumed 1,101,868,760`（1.10 GB） |
| **MASTER VIP → SLAVE VIP 直连**（`tb_vip_ms.sv`） | 2 万笔写 | **`DONE: 20000 tx ok`** ✅（内核内存 2.95 GB） |

**唯一变量 = PASS-THROUGH**。两次运行的 VIP 组件、agent 用法、激励 API、事务数、地址/宽度完全一致。

**结论**：

1. **根因在 Xilinx AXI VIP 的 PASS-THROUGH 模式**（写路径），不是 master/slave 模式本身，也不是我们的激励或自制件
2. **这解释了两个看似矛盾的现象**：
   - 用户"日常使用 VIP 没问题" ⇒ 日常是 **master/slave** 拓扑，不经过 passthrough ✅
   - 我们"必崩" ⇒ 本 IP 的协议验证**必须**用 passthrough（把 VIP 夹在 `DUT.M_AXI` 与内存模型之间），**恰好命中该模式**
3. 与事务量无关：chain 在 **2 万笔**即崩、之前手写激励 40 万笔也在 ~1.1 GB 崩 ⇒ 是固定基线上的一次异常分配
4. 换 xsim 版本（2018.3/2022.2）、换响应端（手搓假 slave / 官方 SLAVE VIP）、换激励源（手写信号级 / 官方 `AXI4_WRITE_BURST`）均复现 ⇒ 收敛到 passthrough 这一环

**最小复现（WebCase 用，两条命令对比）**：

```powershell
powershell -ExecutionPolicy Bypass -File vip/smoke/run_chain.ps1 -Ns 20000   # 含 passthrough → 崩
powershell -ExecutionPolicy Bypass -File vip/smoke/run_ms.ps1    -Ns 20000   # 无 passthrough → 通过
```

**对我们流程的建议**：passthrough 是本 IP 协议验证的唯一形态（VIP 必须夹在 DUT 与内存模型之间），
既然该模式不可用，**继续维持"ModelSim 全量功能 + 轻量协议检查器全量协议"的分工**；
若需第三方协议背书，可考虑把 VIP 换成 master/slave 形态（`DUT.M_AXI → SLAVE VIP` 直接对接，不用 passthrough）。

## 3j. **正确形态（定案）**：`DUT.M_AXI → SLAVE VIP（带 memory model）`，不用 passthrough

**根因回顾**：选错了 VIP 的使用模式——把 PASS_THROUGH 当作"夹在中间的透明监控器"，
但 **VIP 的 SLAVE 模式（带 memory model）本身就同时提供"内存响应 + 协议检查"**，不需要透传。

**官方口径**（PG267 引用，见 `cloud.tencent.com/developer/article/2172750`）：

> "如果测试一个 **AXI Master 接口**，可以声明一个**自带 memory model 的 slave agent**（结尾 `mem_t`）。
>  这种 slave 在 `start_slave()` 之后**自动生成 AXI Slave 时序**，支持数据写入/读出，
>  也支持对 memory 的初始化（`agent.mem_model.backdoor_memory_write`）。"

本 IP 的 `M_AXI` 正是 **AXI Master 接口** ⇒ 应采用该形态。

### 已具备的资产

| 资产 | 说明 |
| --- | --- |
| `vip/axi_vip_mem` | `INTERFACE_MODE = SLAVE`，包内 `axi_vip_mem_slv_mem_t`（**带 memory**） |
| 启动方式 | `agent = new("...", u_slv.inst.IF); agent.set_verbosity(0); agent.start_slave();` |
| 内存预填/读取 API | `agent.mem_model.backdoor_memory_write_4byte(addr, payload32, strb=4'hF)`（`axi_vip_pkg.sv:14670`） |
| 拓扑验证 | `MASTER VIP → SLAVE VIP` 直连已实测**通过**（`tb_vip_ms.sv`，2 万笔写 ⇒ `DONE ok`） |

### 改造清单（把 `tb_efhi_vip.sv` 改成正确形态，3 处）

1. **VIP 实例**：删 passthrough VIP（`u_axi_vip`）与手搓从设备模型；
   改为 `axi_vip_mem u_slv (.aclk(clk), .aresetn(reset_n), .s_axi_*(<DUT 的 m_axi_* 信号>))`
   （VIP 直接接 DUT 的 `M_AXI`，TB 不再驱动任何 AXI 信号）
2. **事件/APS 数据加载**：`mem[...]=...` 改为 `agent.mem_model.backdoor_memory_write_4byte(addr, word32)`
   循环；注意 `addr` 为字节地址、`strb` 默认全 1
3. **逐字节比对**：改为 backdoor 读（`backdoor_memory_read(addr)` 返回一个总线字的 lane，需按 `addr[4:3]` 取 lane），
   或先用"输出地址读回 + 与 golden 比对"的循环实现

**验收判据**：DUT 跑完一窗（`done irq`）+ VIP 协议检查**无 ERROR**（`AXI4_*` 类消息）。

> 注：该形态下 `[pc] AXI protocol check`（轻量检查器）仍可挂在 `M_AXI` 上并行使用（纯被动、无副作用），
> 可作为"双检查器"交叉验证。

## 3k. **最终定性：passthrough 的 monitor 记录机制 vs 我们的负载量级（场景不匹配）**

两篇实战文章（`blog.csdn.net/weixin_30300225/...`、`cnblogs.com/Gmx-cnblogs/...`）给出关键事实：

| 事实 | 原文要点 |
| --- | --- |
| passthrough 的定位 | "**非侵入式**监控"、"**示波器式**观察"、"**定点调试**再开检查/覆盖率" |
| 其默认行为 | "passthrough 模式下的 VIP **默认工作在 monitor 模式**，只监测路径上的信号"；取数据须 `monitor.item_collected_port.get()` |
| **明确的坑** | **"回调/事务记录无过滤：日志与内存暴涨，务必加条件"** |
| 适用场景 | 短时观察、瓶颈定位、间歇性违规捕捉；**"长回归关检查/覆盖率"** |

⇒ **成因**：passthrough 的 monitor 会为**流经的每个事务**建立记录；本 IP 一窗就有**几十万事务**
（事件读 + 20 万次 RMW + 30 万 beat 扫描 + 输出写），远超其"观察/调试"的设计预期 ⇒ 记录持续累积 ⇒ 崩溃。
这与"MPPS 级长跑必崩、`MASTER VIP → SLAVE VIP` 直连通过"完全一致。

**结论（取代此前所有版本）**：

1. **不是用法写错，也不是 VIP 有 bug，而是场景不匹配**：passthrough 用于**短时非侵入观察**，
   我们把它当作**长期在线的验证后端**挂在高吞吐 DUT 上跑几十万事务（量级差 2–3 个数量级）
2. 用户的日常经验（"用过很多次没问题"）成立 —— 日常多为短时观察或 master/slave 形态
3. **本 IP 的正确验证形态**：`DUT.M_AXI → SLAVE VIP（带 memory model）`（§3j），
   不经 monitor 记录路径，已实测可用（`tb_vip_ms.sv`）

## 3d-old. 【已撤回】曾判定为窄写触发

判别实验（`vip/smoke/run_narrow.ps1`）：同一冒烟 TB、同一 VIP、**同 beat 数**，仅改传输宽度：

| 模式 | 参数 | 结果 |
| --- | --- | --- |
| 基线：32B 全宽 4-beat 读 | `NARROW=0` | 20 万笔（80 万 beat）**完成** |
| **4B 窄读**（arsize=2，单 beat） | `NARROW=1` | 40 万笔**完成**，内核内存 69 MB（正常） |
| **4B 窄写**（awsize=2 + 部分 WSTRB lane） | `NARROW=2` | **崩溃**，运行仅 **7 s**，`Total memory consumed so far :14451912`（**14.4 MB**） |

**决定性推理**：

1. 崩溃时**只消耗 14.4 MB**（其他配置为 62.7 / 150 / 540 MB），进程峰值仅 239 MB、宿主 33 GB 空闲
   → **不是容量上限，而是「分配器本身被破坏」**（堆损坏特征：失败与已用量无关）
2. 失败请求恒为 **1,056,768 B**（1 MB+4 KB），在 6 组完全不同的运行中重复出现
   → 是"第一次撞上损坏区域的分配"，而非"池满"
3. **只有窄写触发**，窄读与全宽传输都不触发；两处日志均无协议违规记录（排除"违规记账"）
4. 触发用的 WSTRB lane 与地址是**故意错位**的（A3.4.3 未对齐）→ 说明 VIP 在**窄写 + 部分字节使能**路径上的缓冲索引/长度计算存在越界，写坏自身堆

**为什么这解释了本 IP 的必崩**：本 IP 的 SC（RMW）通道正是「4 字节窄写 + 部分 WSTRB lane」，
一窗有 **20 万次**（读改写各半）——恰好命中该模式；而官方 example / 冒烟 TB / 普通用户多用全宽传输，
故"正常使用没问题"。

**最小复现（可提 Xilinx WebCase）**：

```powershell
powershell -ExecutionPolicy Bypass -File vip/smoke/run_narrow.ps1    # 10 s 内复现（NARROW=2）
```

**产品侧结论**：本次调查**未发现本 IP 的新 bug**（VIP 日志无协议违规记录；本 IP 的 WSTRB lane 是 A3.4.3 对齐的）。

## 4b. 已收回的推断（避免后来者重复踩）

调查过程中有三条推断被后续实验推翻，记录在此：

| # | 曾经的推断 | 被什么推翻 |
| --- | --- | --- |
| 1 | 「VIP 的协议检查违规记账导致内存增长」 | TB（`tb_efhi_vip.sv:194-195`）**早已关闭** Xilinx 专有检查（`clr_xilinx_slave_ready_check()` / `set_xilinx_reset_check_to_warn()`），关闭后不再产生违规记录 |
| 2 | 「撞严格的 64,000,000 B 配额」 | 第 7 次失败点为 62,734,236 B（+1 MB 后仍未跨过 64 M）→ 应为**碎片化**而非固定容量线 |
| 3 | 「`-R`（run-all）路径特有」 | 改用 `-tclbatch` 分段 `run 1 ms`×20（200 万拍）**同样崩** |

**仍然站得住的实测事实**：静态数组不计入该限制（80 MB PASS）；`automatic` 作用域 16 MB PASS；VIP 与编译/精化选项无关；单独 VIP（80 万 beat）与单独 TB（57 万 beat，无 VIP）都不崩；**只有「本 DUT + VIP」组合**在跑到 8–12 ms 之间时崩。

## 5. 若将来仍要深挖

1. 关闭 VIP 的 Xilinx 专有 READY 检查（日志已给出 API 提示：`<hierarchy>.IF.clr_xilinx_slave_ready_check()`）
2. 逐段缩减 DUT 规模（例：只留事件通路、禁用扫描/LDR）做二分
3. 换 Questa 的 qvip（本机未安装）或降低仿真规模
