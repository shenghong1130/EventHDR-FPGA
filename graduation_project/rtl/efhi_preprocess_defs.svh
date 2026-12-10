// ============================================================================
// EFHI-03 FPGA 预处理 IP —— 全局参数与寄存器映射
// 风格约定：扁平端口、clk + 低有效 reset_n、localparam S_xxx 状态机
// ============================================================================
`ifndef EFHI_PREPROCESS_DEFS_SVH
`define EFHI_PREPROCESS_DEFS_SVH

// ---------------------------------------------------------------- ABI / 版本
`define EFHI_ABI                32'h4546_4831      // "EFH1"
`define EFHI_VERSION            32'h0001_0000      // v1.0.0

// ---------------------------------------------------------------- 优化开关（2026-10-25）
// ★WP2-2（SC 侧）：SC RMW 的完成提前到"最后一拍 W 被接受"，**不再等 B 响应**。
//   实测（`+DDR_R_LAT=100 +DDR_B_LAT=100` 延迟注入，模拟真板延迟受限工况）：
//     · SC 写侧 104 → 5 周期/事件；evt 相位 33.08M → 23.13M（−30%）；整窗 35.33M → 25.38M（−28%）
//     · 三份输出仍逐字节 PASS（ACC=104303 不变）
//   为什么真板也安全：全部事务 AWID/ARID 恒 0 ⇒ AXI 同 ID 定序保证"写后读"顺序；
//   且 top 的 ev_done_w / drain_ok 已含 (mux_outstanding==0) 排水护栏 ⇒ 扫描开始前写已落地。
//   对比结论（同一延迟注入档）：**EV 长 burst（段长 8→32）无收益**（33.08M vs 33.14M，反而略慢），
//   真正的瓶颈是每事件一次 SC RMW 的 B 往返 —— 故本轮只启用本开关，EV 段长保持 8。
// ★ 实测结论（2026-10-25）：**默认关闭**。收益很大但会破坏顺序正确性：
//   全矩阵实测 A 档（R7B1 / R1B31 延迟注入）与 S 档（B_LAT=100/200）出现 PASS<3，
//   说明"W 即完成"后下一笔 SC 读可能越过尚未落地的写（真板 HP0/DDRC 不保证跨事务的写后读
//   顺序，同 ID 只保证**同方向**定序）。要拿这 −28% 必须做真正的 **SC 侧多笔队列 + 冲突检查**
//   （同址 RMW 串行、异址可并行），而不是提前完成。
//   保留此开关供后续实验：`+define+SC_DONE_AT_W` 或取消下面一行的注释。
// `define SC_DONE_AT_W

// ---------------------------------------------------------------- 几何
`define EFHI_SENSOR_W           16'd1280
`define EFHI_SENSOR_H           16'd720
`define EFHI_OUT_W              16'd800
`define EFHI_OUT_H              16'd600
`define EFHI_NUM_BINS           3'd5
`define EFHI_ROI_X0             16'd240
`define EFHI_ROI_Y0             16'd60

// 体素/张量字节数（便于地址与长度校验）
//
// ★§158（2026-10-31）：加 `ifndef 保护，允许整板仿真按规模切换。
//   用户明确要求「仿真和优化都必须建立在整板仿真上」，但整板 TB 跑全量
//   9.6 MB（= 300,000 拍扫描）要约 50 分钟墙钟，迭代成本过高。
//
//   本宏同时决定三件事，所以缩小它 = 清零/扫描/量化同步缩小，路径完全不变：
//     · T_CLEAR 的清零量（CLEAR_LEN=0 时用它）
//     · absmax_quant.elem_count = 本值/4 ⇒ total_beats = 本值/32
//     · scratch A/B 面的有效长度
//
//   用法（编译期，仅仿真）：
//     vlog ... +define+EFHI_SCRATCH_BYTES=32'd960000    # 1/10，扫描 30,000 拍
//     vlog ... +define+EFHI_SCRATCH_BYTES=32'd96000     # 1/100，冒烟
//   不传 ⇒ 用下面的默认全量值（综合与上板一律走默认，行为不变）。
`ifndef EFHI_SCRATCH_BYTES
  `define EFHI_SCRATCH_BYTES    32'd9_600_000      // 600*800*5*4
`endif
`define EFHI_EVENT_OUT_BYTES    32'd2_400_000      // 600*800*5
`define EFHI_LDR_OUT_BYTES      32'd1_440_000      // 600*800*3
`define EFHI_REC_BYTES          6'd16             // Event2D 记录长度

// ---------------------------------------------------------------- 寄存器偏移（AXI4-Lite，字对齐）
`define REG_ID                  12'h000
`define REG_VERSION             12'h004
`define REG_CTRL                12'h008      // bit0 START(自清 1拍), bit1 ABORT(1拍), bit2 IRQ_EN, bit3 SOFT_RESET(自清, 回读恒0)
`define REG_WINDOW_ID           12'h00C
`define REG_WINDOW_END_LO     12'h010
`define REG_WINDOW_END_HI     12'h014
`define REG_WINDOW_US           12'h018      // 合法值 5000 / 10000（µs）；其他值拒绝写入并置 ERROR_CODE=5
`define REG_DROP_ROI            12'h01C      // 窗内但 ROI 越界丢弃数（DROPPED 的子集，统计用）
`define REG_FLAGS               12'h024      // bit1 LDR_ENABLE, bit2 RESIZE3X3, bit3 LEGACY_ROUND, bit4 EVT_BIG_ENDIAN,
                                            // bit5 INPUT_BGR, bit6 WIN_CENTER（窗口以 center 为中心，默认 0）
`define REG_ABSMAX              12'h028
`define REG_ACCEPTED            12'h02C
`define REG_DROPPED             12'h030
`define REG_ERROR_CODE          12'h034
`define REG_STATUS              12'h038      // bit0 BUSY, bit1 EVENT_DONE, bit2 LDR_DONE, bit3 PAIR_READY,
                                             // bit4 SCAN_DONE, bit5 QUANT_DONE, bit6 CLEAR_DONE, bit7 DDR_READY
                                             // 实现位置：top L413 (bit1~3 与 bit6)、L392/L396/L398 (bit1/4/5)、
                                             //           L257 (bit7 = ddr_ready_r，MIG init_calib_complete 打一拍)
`define REG_IRQ_STATUS          12'h03C      // W1C
`define REG_COMPLETED_WINDOW    12'h040
`define REG_EVENT_OUT_BYTES     12'h044
`define REG_LDR_OUT_BYTES       12'h04C
`define REG_WATCHDOG_CYCLES     12'h054
// 0x058 ~ 0x064 空置（原 INPUT_GEOMETRY / OUTPUT_GEOMETRY 已删除：几何固定 1280×720 → 800×600，无自由度）
`define REG_EVENT_OUT_ADDR_LO   12'h068
`define REG_EVENT_OUT_ADDR_HI   12'h06C
`define REG_LDR_OUT_ADDR_LO     12'h070
`define REG_LDR_OUT_ADDR_HI     12'h074
`define REG_EVT_ADDR_LO         12'h078      // 本窗事件记录起始字节地址（PS 写时对齐得到）
`define REG_EVT_ADDR_HI         12'h07C
`define REG_REC_COUNT           12'h080      // 本窗记录数
`define REG_SKEW_US             12'h084      // v2：地址空置（解码已删 ✓，写被忽略 ✓）；宏保留供 TB/兼容引用 ✓
`define REG_SCRATCH_A_LO        12'h088
`define REG_SCRATCH_A_HI        12'h08C
`define REG_SCRATCH_B_LO        12'h090
`define REG_SCRATCH_B_HI        12'h094
`define REG_APS_ADDR_LO         12'h098
`define REG_APS_ADDR_HI         12'h09C
`define REG_APS_STRIDE          12'h0A0
`define REG_ROI_XY              12'h0A4      // {y0[15:0], x0[15:0]}
`define REG_NUM_ENGINES         12'h0A8
`define REG_HOT_EN              12'h0D0      // [0]=使能热点剔除，[7:4]=有效坏点数(1..4)
`define REG_HOT0                12'h0D4      // {y[15:0], x[15:0]} ROI 归一化坐标
`define REG_HOT1                12'h0D8
`define REG_HOT2                12'h0DC
`define REG_HOT3                12'h0E0
`define REG_HOT_DROP            12'h0E4      // 只读：被剔除的热点事件数

// ---- §168（2026-11-02）上板定位：事件窗口与首条记录（全部只读）----
//   目的：上板 ACCEPTED=0 时，一次 mrd 就能区分
//     · 窗口边界算错（t0q/t1q 与预期不符）
//     · 首条时间戳就在窗外（first_t < t0q 或 >= t1q）
//     · 坐标越界（first_xy 落在 ROI 外）
//     · 根本没读到数据（flags[7] seen=0）
//   ★地址刻意选 16 B 对齐（0x200/0x210/0x220/0x230）：ModelSim 下 PS VIP 的
//     read_data 只对 addr[3:0]==0 的地址返回数据，选对齐地址才能在板级仿真里经 AXI 读回。
`define REG_DBG_T0_LO           12'h200      // RO：t0q[31:0]
`define REG_DBG_T0_HI           12'h204      // RO：t0q[63:32]
`define REG_DBG_T1_LO           12'h208      // RO：t1q[31:0]
`define REG_DBG_T1_HI           12'h20C      // RO：t1q[63:32]
`define REG_DBG_FIRST_T         12'h210      // RO：首条记录时间戳 cur_t[31:0]
`define REG_DBG_FIRST_XY        12'h220      // RO：{y[15:0], x[15:0]}（原始坐标，未减 ROI）
`define REG_DBG_EVT_FLAGS       12'h230      // RO：{seen,order_err,hot_hit,accept,in_roi,in_win,beat_buf_v,rsvd}
`define REG_EXP_END_LO          12'h0E8      // 曝光结束（µs）低 32 位
`define REG_EXP_END_HI          12'h0EC      // 曝光结束 高 32 位
`define REG_FRAME_SPAN          12'h0F0      // 整帧时间（µs），用于算 center
// ---- WP1：scratch 清零（IP 内完成，替代 PS 侧 72 ms 逐字清零）------------------
//   注：0x0F4~0x0FF 已预留作 AXI 错误分类观测寄存器（交接说明 §11.4），本组从 0x100 起
`define REG_CLEAR_CTRL          12'h100      // bit0 EN(窗口开始自动清本窗面), bit1 手动触发(自清), bit2 双面(清两面)
`define REG_CLEAR_ADDR_LO       12'h104      // 只读：本次清零的起始地址（低 32 位）
`define REG_CLEAR_ADDR_HI       12'h108      // 只读：本次清零的起始地址（高 32 位）
`define REG_CLEAR_LEN           12'h10C      // 清零字节数（0 = 用默认 EFHI_SCRATCH_BYTES）
`define REG_CLEAR_CYCLES        12'h110      // 只读：清零耗时拍数（app 打点用）
`define F_WIN_CENTER            (1 << 6)     // FLAGS[6]：窗口以 center 为中心

// ---------------------------------------------------------------- FLAGS 位
// ⚠ FLAGS[6] 语义：**WIN_CENTER**（窗口以 center 为中心）——实现侧 `efhi_preprocess_top.sv:284`
//   按 `flags[6]` 判定，掩码见 `F_WIN_CENTER`。早先此处误写为 LDR_SIGNED（该功能未实现），
//   2026-10-23 统一为 WIN_CENTER；旧名 `FLAG_LDR_SIGNED` 已删除（无任何代码引用它）。
`define FLAG_LDR_ENABLE         1
`define FLAG_RESIZE3X3          2        // APS 4K→720P：3×3 面积平均（cv::resize INTER_AREA 等价）
`define FLAG_LEGACY_ROUND       3
`define FLAG_EVT_BIG_ENDIAN     4
`define FLAG_INPUT_BGR          5
`define FLAG_WIN_CENTER         6        // FLAGS[6]：窗口以 center 为中心（等价掩码 `F_WIN_CENTER`）

// ---------------------------------------------------------------- ERROR_CODE
`define ERR_NONE                4'd0
`define ERR_AXI                 4'd1
`define ERR_SATURATE            4'd2
`define ERR_EVT_PROTOCOL        4'd3
`define ERR_ORDER               4'd4         // 时间戳单调性破坏（防呆）
`define ERR_CONFIG              4'd5
`define ERR_LDR                 4'd6
`define ERR_TIMEOUT             4'd9

// ---------------------------------------------------------------- Q12 / 倒数乘法
`define Q12_ONE                 13'd4096
`define Q12_FRAC_MASK           12'hFFF

// 时间窗 T：WINDOW_US 寄存器可写，合法值 5000 / 10000 µs（复位默认 10000）
`define EFHI_T_US               32'd10000     // 复位默认值（= 10 ms）
`define EFHI_T_5MS              32'd5000
`define EFHI_T_10MS             32'd10000
// K_Q = round(16384 * 2^B / T)（B = KQ_SHIFT_B = 16）；top 内按 WINDOW_US 二选一
// B 由 16 提到 28：B=16 时 K_Q 的取整误差 (0.5/2^B) 被 dt(≤T) 放大到约 0.076，
// 使 K_Q 模式与精确除法产生约 1% 的 1-LSB 差异；B=28 时该误差降到 1.9e-5（差异可忽略）。
`define KQ_SHIFT_B              5'd28
`define EFHI_KQ_5MS             30'd879_609_302   // round(16384*2^28/5000)
`define EFHI_KQ_10MS            30'd439_804_651   // round(16384*2^28/10000)

// ---------------------------------------------------------------- 分片
`define BAND_SHIFT              3'd3          // 区带 = y >> BAND_SHIFT
`define MAX_ENGINES             4'd8
// 引擎数建议：100 MEPS（相机峰值）在 ZU15EG（6–8 GB/s 有效）自 4 引擎起，
// 经 `NUM_ENGINES` 寄存器可运行时配置（4 → 8）。

`endif // EFHI_PREPROCESS_DEFS_SVH

