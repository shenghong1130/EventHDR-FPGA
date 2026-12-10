// ============================================================================
// efhi_preprocess_top —— EFHI-03 FPGA 预处理 IP 顶层
//
//   事件通路：evt_reader → q12_weight → accum_engine × N → (scratch) → absmax_quant
//   LDR 通路：ldr_path
//   控制面：  ctrl_regs_axi_lite（AXI4-Lite）
//   数据面：  axi_master_mux（AXI4 主口，方案 A）
//
//   阶段调度（ping-pong）：S_EVT(窗 n 累加到 scratch A) ∥ S_SCANQUANT(窗 n−1, scratch B)
// ============================================================================
`include "efhi_preprocess_defs.svh"

module efhi_preprocess_top #(
  parameter int NUM_ENGINES      = 4,
  parameter int C_S_AXI_ADDR_WIDTH = 12,
  parameter int M_AXI_ADDR_WIDTH   = 64,
  parameter int M_AXI_DATA_WIDTH   = 256,
  parameter int M_AXI_ID_WIDTH     = 4,
  // WP5: 1 = scratch(SC/SCAN/CLEAR) 走 PL DDR(MIG native UI); 0 = 全走 AXI(仿真默认, 与基线一致)
  parameter bit SCRATCH_NATIVE     = 1'b0
)(
  input  logic clk,
  input  logic reset_n,

  // ---------------- AXI4-Lite slave（控制/状态）
  input  logic [C_S_AXI_ADDR_WIDTH-1:0] s_axi_awaddr,
  input  logic                          s_axi_awvalid,
  output logic                          s_axi_awready,
  input  logic [31:0]                   s_axi_wdata,
  input  logic [3:0]                    s_axi_wstrb,
  input  logic                          s_axi_wvalid,
  output logic                          s_axi_wready,
  output logic [1:0]                    s_axi_bresp,
  output logic                          s_axi_bvalid,
  input  logic                          s_axi_bready,
  input  logic [C_S_AXI_ADDR_WIDTH-1:0] s_axi_araddr,
  input  logic                          s_axi_arvalid,
  output logic                          s_axi_arready,
  output logic [31:0]                   s_axi_rdata,
  output logic [1:0]                    s_axi_rresp,
  output logic                          s_axi_rvalid,
  input  logic                          s_axi_rready,

  // ---------------- AXI4 master（DDR）
  output logic [M_AXI_ID_WIDTH-1:0]         m_axi_awid,
  output logic [M_AXI_ADDR_WIDTH-1:0]       m_axi_awaddr,
  output logic [7:0]                        m_axi_awlen,
  output logic [2:0]                        m_axi_awsize,
  output logic [1:0]                        m_axi_awburst,
  output logic                              m_axi_awvalid,
  input  logic                              m_axi_awready,
  output logic [M_AXI_DATA_WIDTH-1:0]       m_axi_wdata,
  output logic [M_AXI_DATA_WIDTH/8-1:0]     m_axi_wstrb,
  output logic                              m_axi_wlast,
  output logic                              m_axi_wvalid,
  input  logic                              m_axi_wready,
  input  logic [M_AXI_ID_WIDTH-1:0]         m_axi_bid,
  input  logic [1:0]                        m_axi_bresp,
  input  logic                              m_axi_bvalid,
  output logic                              m_axi_bready,
  output logic [M_AXI_ID_WIDTH-1:0]         m_axi_arid,
  output logic [M_AXI_ADDR_WIDTH-1:0]       m_axi_araddr,
  output logic [7:0]                        m_axi_arlen,
  output logic [2:0]                        m_axi_arsize,
  output logic [1:0]                        m_axi_arburst,
  output logic                              m_axi_arvalid,
  input  logic                              m_axi_arready,
  input  logic [M_AXI_ID_WIDTH-1:0]         m_axi_rid,
  input  logic [M_AXI_DATA_WIDTH-1:0]       m_axi_rdata,
  input  logic [1:0]                        m_axi_rresp,
  input  logic                              m_axi_rlast,
  input  logic                              m_axi_rvalid,
  output logic                              m_axi_rready,

  // ---------------- AXI4 master：EV 事件读（★独立主口，由 DataMover#1(MM2S) 驱动）
  //   纯读用途：AW/W/B 侧由 IP 内部接常量（awvalid=0/wvalid=0/bready=1）
  //   ⇒ SmartConnect 侧看到的是一个完整 AXI 口，不依赖 HAS_WRITE=0 的支持度
  output logic [M_AXI_ID_WIDTH-1:0]         m_axi_ev_awid,
  output logic [M_AXI_ADDR_WIDTH-1:0]       m_axi_ev_awaddr,
  output logic [7:0]                        m_axi_ev_awlen,
  output logic [2:0]                        m_axi_ev_awsize,
  output logic [1:0]                        m_axi_ev_awburst,
  output logic                              m_axi_ev_awvalid,
  input  logic                              m_axi_ev_awready,
  output logic [M_AXI_DATA_WIDTH-1:0]       m_axi_ev_wdata,
  output logic [M_AXI_DATA_WIDTH/8-1:0]     m_axi_ev_wstrb,
  output logic                              m_axi_ev_wlast,
  output logic                              m_axi_ev_wvalid,
  input  logic                              m_axi_ev_wready,
  input  logic [M_AXI_ID_WIDTH-1:0]         m_axi_ev_bid,
  input  logic [1:0]                        m_axi_ev_bresp,
  input  logic                              m_axi_ev_bvalid,
  output logic                              m_axi_ev_bready,
  output logic [M_AXI_ID_WIDTH-1:0]         m_axi_ev_arid,
  output logic [M_AXI_ADDR_WIDTH-1:0]       m_axi_ev_araddr,
  output logic [7:0]                        m_axi_ev_arlen,
  output logic [2:0]                        m_axi_ev_arsize,
  output logic [1:0]                        m_axi_ev_arburst,
  output logic                              m_axi_ev_arvalid,
  input  logic                              m_axi_ev_arready,
  input  logic [M_AXI_ID_WIDTH-1:0]         m_axi_ev_rid,
  input  logic [M_AXI_DATA_WIDTH-1:0]       m_axi_ev_rdata,
  input  logic [1:0]                        m_axi_ev_rresp,
  input  logic                              m_axi_ev_rlast,
  input  logic                              m_axi_ev_rvalid,
  output logic                              m_axi_ev_rready,

  // ---------------- AXI4 master：APS 行读（★独立主口，由 DataMover#2(MM2S) 驱动）
  //   纯读用途：AW/W/B 侧由 IP 内部接常量
  //   ★价值：一行 3840 B 跨 4KB，原 mux 要手动切成多段（seg_len_4kb）；
  //     DataMover 内部自动拆 burst ⇒ 一次命令读完一行
  output logic [M_AXI_ID_WIDTH-1:0]         m_axi_aps_awid,
  output logic [M_AXI_ADDR_WIDTH-1:0]       m_axi_aps_awaddr,
  output logic [7:0]                        m_axi_aps_awlen,
  output logic [2:0]                        m_axi_aps_awsize,
  output logic [1:0]                        m_axi_aps_awburst,
  output logic                              m_axi_aps_awvalid,
  input  logic                              m_axi_aps_awready,
  output logic [M_AXI_DATA_WIDTH-1:0]       m_axi_aps_wdata,
  output logic [M_AXI_DATA_WIDTH/8-1:0]     m_axi_aps_wstrb,
  output logic                              m_axi_aps_wlast,
  output logic                              m_axi_aps_wvalid,
  input  logic                              m_axi_aps_wready,
  input  logic [M_AXI_ID_WIDTH-1:0]         m_axi_aps_bid,
  input  logic [1:0]                        m_axi_aps_bresp,
  input  logic                              m_axi_aps_bvalid,
  output logic                              m_axi_aps_bready,
  output logic [M_AXI_ID_WIDTH-1:0]         m_axi_aps_arid,
  output logic [M_AXI_ADDR_WIDTH-1:0]       m_axi_aps_araddr,
  output logic [7:0]                        m_axi_aps_arlen,
  output logic [2:0]                        m_axi_aps_arsize,
  output logic [1:0]                        m_axi_aps_arburst,
  output logic                              m_axi_aps_arvalid,
  input  logic                              m_axi_aps_arready,
  input  logic [M_AXI_ID_WIDTH-1:0]         m_axi_aps_rid,
  input  logic [M_AXI_DATA_WIDTH-1:0]       m_axi_aps_rdata,
  input  logic [1:0]                        m_axi_aps_rresp,
  input  logic                              m_axi_aps_rlast,
  input  logic                              m_axi_aps_rvalid,
  output logic                              m_axi_aps_rready,

  // ---------------- WP5：PL 侧 DDR4（MIG native UI / local bus）接口
  //   语义：UI 字 = 8 x DQ = 256 bit = 32 B；**1 条命令 = 1 个 UI 字**（BL8 = 1 字）
  input  logic                              clk_ui,           // MIG ui_clk（300MHz，native UI 的同步时钟）
  input  logic                              ddr_ready,        // MIG init_calib_complete
  output logic [28:0]                       app_addr,         // UI 字地址（29 位）
  output logic [2:0]                        app_cmd,          // 0=写 1=读
  output logic                              app_en,
  input  logic                              app_rdy,
  output logic [M_AXI_DATA_WIDTH-1:0]       app_wdf_data,
  output logic                              app_wdf_wren,
  output logic                              app_wdf_end,
  output logic [M_AXI_DATA_WIDTH/8-1:0]     app_wdf_mask,     // 1 = 屏蔽
  input  logic                              app_wdf_rdy,
  input  logic [M_AXI_DATA_WIDTH-1:0]       app_rd_data,
  input  logic                              app_rd_data_valid,
  input  logic                              app_rd_data_end,

  // ---------------- 中断
  output logic irq
);
  // ---------------------------------------------------------------- 配置/状态线
  logic        start_pulse, abort_pulse, irq_en;
  logic [31:0] window_id, window_us, rec_count, aps_stride, watchdog_cycles;
  logic [63:0] window_end, evt_addr, event_out_addr, ldr_out_addr;
  logic [63:0] scratch_a_addr, scratch_b_addr, aps_addr;
  logic [7:0]  flags;
  logic [31:0] dbg_state;                  // 0x0B0 调试寄存器（赋值见文件末尾）
// 热点像素剔除（方案 A）
logic        hot_en_r;
logic [31:0] hot0_r, hot1_r, hot2_r, hot3_r, evt_hot_drop;
// 窗口中心化（PS 给曝光结束 + 整帧时间）
logic [63:0] exp_end_r;
logic [31:0] frame_span_r;
logic [63:0] exp_center;
logic [63:0] win_end_eff;
logic [31:0] dbg2_state;                 // 0x0B4 调试寄存器 #2（量化器/scan 相）
logic [31:0] dbg3_state;                 // 0x0B8 调试寄存器 #3（abs.rd_cnt）
logic [31:0] dbg4_state;                 // 0x0BC 调试寄存器 #4（abs.iss_cnt / ifq）
logic [31:0] dbg5_state;                 // 0x0C0 调试寄存器 #5（AXI 错误子码）
logic [63:0] dbg6_state;                 // 0x0C4 首错地址
logic [31:0] dbg7_state;                 // 0x0C8 首错方向
  // ★§188 上板取证计数器（只读；定位"少 32 拍"落在哪一段。出正式 bit 时可整段删除）
  logic [31:0] dbg9_state;                 // 0x0F4 {scan 受理次数[15:0], UI 请求完成次数[15:0]}
  logic [31:0] dbg10_state;                // 0x0F8 {UI 返回 beat 数[15:0], 送 absmax 的 beat 数[15:0]}
  // ★§168：事件窗口/首条记录的调试观测（evt_reader → ctrl_regs 0x0D0~0x0F0）
  logic [63:0] evt_dbg_t0, evt_dbg_t1;
  logic [31:0] evt_dbg_first_t, evt_dbg_first_xy;
  logic [7:0]  evt_dbg_flags;
  logic [15:0] roi_x0, roi_y0;
  logic [3:0]  num_engines;

  logic [31:0] st_absmax, st_accepted, st_dropped, st_completed_window;
  logic [31:0] drop_roi;                   // 窗内 ROI 越界丢弃数（evt_reader 统计，回读 DROP_ROI）
  logic [3:0]  st_error_code, axi_err_code;
  logic        cfg_err;                    // WINDOW_US 配置错误（来自 ctrl_regs）
  logic        acc_sat;                    // Q12 累加饱和（引擎阵列，赋值见下）
  // 注：quant_clip（量化 clip_seen）在扫描量化区声明（先于 error 链）
  logic        soft_reset_pulse;           // CTRL.bit3 自清写 → 1 拍脉冲

  // 数据通路软复位：SOFT_RESET / ABORT 均立即中止当前事务并回到 IDLE；寄存器配置保留。
  // 注：当前为“立即中止”实现——AXI 主口在途事务不等排空；优雅中止（等 outstanding
  // 排空后确认）随 axi_master_mux 的多未完成队列一并实现（见 rtl/README TODO #7）。
  logic dp_reset_n;
  logic wd_expired;                        // 看门狗超时（当拍；取值见状态汇总区）
  // ---- 优雅排空（graceful drain）
  //   SOFT_RESET / ABORT 不再"立即切"（那会截断在途 burst，违反 AXI 且可能用旧上下文写回）；
  //   改为：置 abort_pending → 状态机进 T_DRAIN → 等 AXI 主口在途事务归零 → abort_fire 1 拍复位数据通路。
  //   窗收尾（T_LDR 完成）同样先排空再翻转 ping-pong，避免在途事务跨窗。
  logic [31:0] mux_outstanding_axi;        // AXI 实例在途事务数
  // ★注意：SCRATCH_NATIVE=0 时不例化 u_mux_ui ⇒ 本信号无驱动源。
  //   若无驱动，仿真里会是 X 并污染 `mux_outstanding` ⇒ drain_ok 永不为真 ⇒ timeout。
  //
  // ★★ 不能写成 `logic x = 0;`（原写法）：
  //   那是**变量初始化（等价 initial 赋值）**，与 u_mux_ui 的 output 端口
  //   构成**多驱动**。ModelSim 2020.4 直接报
  //     Error (vsim-3839) 'clr_wr_done_ui' ... is multiply driven ⇒ Error loading design
  //   而 10.6d 只给警告 ⇒ 该缺陷长期未暴露。
  //   改用 generate 互斥驱动：两个分支各自是这 3 个信号的**唯一**驱动源。
  logic [31:0] ui_os_cnt;                  // ui 实例在途事务数
  logic        clr_wr_gnt_ui;              // §86：CLEAR 走 ui 实例时的 gnt/done
  logic        clr_wr_done_ui;

  generate if (!SCRATCH_NATIVE) begin : g_no_ui_drv
    // SCRATCH_NATIVE=0：u_mux_ui 不存在 ⇒ 常量驱动，避免 X 污染
    assign ui_os_cnt      = 32'd0;
    assign clr_wr_gnt_ui  = 1'b0;
    assign clr_wr_done_ui = 1'b0;
  end endgenerate
  // ★§85 全量审查修复：drain/done 判据必须**合并两路在途**
  //   原 `mux_outstanding` 只取 u_mux_axi 的输出 ⇒ native 下 ui 通道的 SC/SCAN/CLEAR
  //   在途事务完全不计入 ⇒ drain_ok / ev_done_w / T_CLEAR 出口可能提前为真
  //   （切面时 ui 上还有未回收的写 ⇒ 污染下一窗）。
  logic [31:0] mux_outstanding;            // = AXI + ui（合计）
  // ★§96 实验结论：改成只取 AXI 后 voxel 差异**完全不变**（仍 590504 B）⇒ 排除该嫌疑，恢复合并。
  assign mux_outstanding = mux_outstanding_axi + ui_os_cnt;
  logic        abort_pending;
  logic        abort_fire;
  logic        drain_ok;                   // 排空完成判据（赋值见文件末尾）
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n)                            abort_pending <= 1'b0;
    else if (soft_reset_pulse | abort_pulse) abort_pending <= 1'b1;
    else if (abort_fire)                     abort_pending <= 1'b0;
  end
  // 注：abort_fire 的赋值放在状态机声明之后（enum 字面量不支持前向引用）
  assign dp_reset_n = reset_n & ~abort_fire & ~wd_expired;   // 看门狗仍立即中止（安全优先）

  // 阶段完成信号：ev_done/quant_done/ldr_done 在下方已声明，此处补内部辅助信号
  logic ev_done_w, ev_done_r;
  logic ev_fired_q, ev_start_q;          // 本窗已启动过扫描（防重复 start）

  // scratch RMW 汇聚信号（须先于 axi_master_mux 实例声明，避免隐式 net）
  logic        acc_rmw_req, acc_done, sc_rd_val, sc_gnt;
  logic [1:0]  acc_rd_val_tag, acc_done_tag;      // A1：SC 事务来源 tag 的回送
  // RMW 请求仲裁状态（声明提前：供 mux 例化处的 sc_req_tag 引用）
  logic        sc_owner_v;                 // 有已选中引擎（事务进行中）
  logic [3:0]  sc_owner;                   // 选中引擎号
  logic [3:0]  rr_ptr;                     // 轮转指针
  // A2：SC 写数据/选择（每引擎一路；声明提前供 mux 例化引用）
  logic [NUM_ENGINES*32-1:0] eng_rmw_lo, eng_rmw_hi;
  logic [NUM_ENGINES*2-1:0]  eng_rmw_sel;
  logic [63:0] acc_rmw_addr;
  logic [31:0] acc_rmw_lo, acc_rmw_hi, acc_rdata_lo, acc_rdata_hi;
  logic [1:0]  acc_rmw_sel;
  logic [31:0] st_status, st_event_out_bytes, st_ldr_out_bytes;
  // ★STATUS.bit7 (DDR_READY) 必须反映 MIG 的 init_calib_complete。
  //   bug：st_status[7] 在原 RTL 里从未被赋值（恒 0），app 用它当门禁会永久误判
  //        「DDR 未就绪」；上板读到的 DDR_READY=0 与 MIG 实际状态无关。
  //   修法：用独立寄存器跟随 ddr_ready，输出时拼到 bit7，
  //        避免被 T_IDLE/T_EVT/T_DONE 等处对 st_status 的整体赋值覆盖。
  logic        ddr_ready_r;
  wire  [31:0] st_status_out;
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) ddr_ready_r <= 1'b0;
    else          ddr_ready_r <= ddr_ready;
  end
  assign st_status_out = {st_status[31:8], ddr_ready_r, st_status[6:0]};
  logic        scan_done_w;             // absmax 扫描结束（计时用）
  logic [2:0]  st_irq_src;
  logic [2:0]  irq_status_lat;   // 来自 u_ctrl 的 W1C 锁存中断源
  // ---- WP1：scratch 清零（IP 内完成）--------------------------------------------
  logic        clear_en;                // CTRL[0x100].0：窗口开始自动清本窗面
  logic [31:0] clear_len;               // 清零字节数（0 = 用默认）
  logic        clr_start, clr_busy, clr_done;
  // ★§108：本窗清零是否**真正启动过**（看到过 clr_busy=1）
  //   scratch_clear 的 done 是**电平**（保持到下一次 start），所以窗 n+1 进 T_CLEAR 时
  //   clr_done 仍是窗 n 的 1 ⇒ 退态条件立即成立 ⇒ 清零被推迟到累加之后（把结果清成 0）。
  //   实测：双窗时窗1 的 event_int8 有 4 字节 got=00（整拍为 0）。
  logic        clr_started;
  logic [63:0] clr_addr;
  logic [31:0] clr_cycles, clr_beats_issued;
  logic        clr_wr_req, clr_wr_zero, clr_wr_gnt, clr_wr_done;
  logic [63:0] clr_wr_addr;
  logic [7:0]  clr_wr_beats;
  logic        clear_done_r;            // STATUS.bit6：本窗清零已完成
  // ★WP1：事件阶段的启动脉冲（**必须在清零结束之后**）
  //   原先用 start_pulse 直接启动 evt_reader ⇒ 清零（T_CLEAR）与事件累加并发写同一片
  //   scratch ⇒ 竞争 ⇒ 累加值被清零覆盖（实测 voxel_q12 差 8589 B）。
  //   现在：T_IDLE→T_EVT（不清零）或 T_CLEAR→T_EVT（清零）时才拉起 evt_start。
  logic        evt_start;
  wire [63:0]  scratch_cur;             // 本窗所用面（定义见阶段调度区；清零引擎要用）

  // ---------------------------------------------------------------- 控制面
  // LDR 调试直连（必须先声明：u_ctrl 例化在其前即引用）
  logic [31:0] ldr_dbg_r0, ldr_dbg_r1, ldr_dbg_r1a;
  logic [31:0] ldr_dbg_col_a, ldr_dbg_col_b, ldr_dbg_sum;

  ctrl_regs_axi_lite #(.C_S_AXI_ADDR_WIDTH(C_S_AXI_ADDR_WIDTH)) u_ctrl (
    .clk(clk), .reset_n(reset_n),
    .s_axi_awaddr(s_axi_awaddr), .s_axi_awvalid(s_axi_awvalid), .s_axi_awready(s_axi_awready),
    .s_axi_wdata(s_axi_wdata), .s_axi_wstrb(s_axi_wstrb), .s_axi_wvalid(s_axi_wvalid), .s_axi_wready(s_axi_wready),
    .s_axi_bresp(s_axi_bresp), .s_axi_bvalid(s_axi_bvalid), .s_axi_bready(s_axi_bready),
    .s_axi_araddr(s_axi_araddr), .s_axi_arvalid(s_axi_arvalid), .s_axi_arready(s_axi_arready),
    .s_axi_rdata(s_axi_rdata), .s_axi_rresp(s_axi_rresp), .s_axi_rvalid(s_axi_rvalid), .s_axi_rready(s_axi_rready),
    .start_pulse(start_pulse), .abort_pulse(abort_pulse), .irq_en(irq_en),
    .irq_status(irq_status_lat),
    .window_id(window_id), .window_end(window_end), .window_us(window_us), .flags(flags),
    .evt_addr(evt_addr), .rec_count(rec_count),
    .event_out_addr(event_out_addr), .ldr_out_addr(ldr_out_addr),
    .scratch_a_addr(scratch_a_addr), .scratch_b_addr(scratch_b_addr),
    .aps_addr(aps_addr), .aps_stride(aps_stride),
    .o_hot_en(hot_en_r), .o_hot0(hot0_r), .o_hot1(hot1_r),
  .o_hot2(hot2_r), .o_hot3(hot3_r), .i_hot_drop(evt_hot_drop),
      .i_dbg_r0(ldr_dbg_r0), .i_dbg_r1(ldr_dbg_r1), .i_dbg_r1a(ldr_dbg_r1a),
      .i_dbg_col_a(ldr_dbg_col_a), .i_dbg_col_b(ldr_dbg_col_b), .i_dbg_sum(ldr_dbg_sum),
  .o_exp_end(exp_end_r), .o_frame_span(frame_span_r),
  .dbg_state(dbg_state),
  .dbg2_state(dbg2_state),
  .dbg3_state(dbg3_state),
  .dbg4_state(dbg4_state),
  .dbg5_state(dbg5_state),
  .dbg6_state(dbg6_state),
  .dbg7_state(dbg7_state),
  // ★§168：0x0D0~0x0F0 窗口/首条记录调试观测
  .dbg8_t0(evt_dbg_t0), .dbg8_t1(evt_dbg_t1),
  .dbg8_first_t(evt_dbg_first_t), .dbg8_first_xy(evt_dbg_first_xy), .dbg8_flags(evt_dbg_flags),
  // ★§188 上板取证
  .dbg9_state(dbg9_state), .dbg10_state(dbg10_state),
    .roi_x0(roi_x0), .roi_y0(roi_y0), .num_engines(num_engines), .watchdog_cycles(watchdog_cycles),
    .cfg_err(cfg_err), .soft_reset_pulse(soft_reset_pulse),
    .st_absmax(st_absmax), .st_accepted(st_accepted), .st_dropped(st_dropped), .st_drop_roi(drop_roi),
    .st_error_code(st_error_code), .st_status(st_status_out), .st_completed_window(st_completed_window),
    .st_event_out_bytes(st_event_out_bytes), .st_ldr_out_bytes(st_ldr_out_bytes), .st_irq_src(st_irq_src),
    // ---- WP1：清零控制 ----
    .o_clear_en(clear_en), .o_clear_len(clear_len),
    .i_clear_addr(clr_addr), .i_clear_cycles(clr_cycles)
  );

  // ---------------------------------------------------------------- scratch 清零（WP1）
  //   清本窗所用面（scratch_cur）；走主口 OUT 写通道的多拍 burst（全零模式）。
  //   地址/长度：scratch_cur + (clear_len ? clear_len : EFHI_SCRATCH_BYTES)。
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) clr_start <= 1'b0;
    else begin
      clr_start <= 1'b0;
      if (start_pulse && clear_en) clr_start <= 1'b1;   // 进入 T_CLEAR 的那一拍发起
    end
  end

  scratch_clear #(.DATA_W(M_AXI_DATA_WIDTH), .MAX_BEATS(128)) u_clear (
    .clk(clk), .reset_n(dp_reset_n),
    .start(clr_start), .base(scratch_cur),
    .len((clear_len != 32'd0) ? clear_len : `EFHI_SCRATCH_BYTES),   // 0 = 用默认全量
    .wr_req(clr_wr_req), .wr_addr(clr_wr_addr), .wr_beats(clr_wr_beats), .wr_zero(clr_wr_zero),
    .wr_gnt(clr_wr_gnt),
    .busy(clr_busy), .done(clr_done), .cycles(clr_cycles), .beats_issued(clr_beats_issued)
  );
  assign clr_addr = scratch_cur;

  // STATUS.bit6 = 本窗清零完成（窗口开始时清零；等主口排空才算真正完成）
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n)            clear_done_r <= 1'b0;
    else if (start_pulse)       clear_done_r <= 1'b0;
    else if (clr_done && (mux_outstanding == 32'd0)) clear_done_r <= 1'b1;
  end

  // ---------------------------------------------------------------- 阶段调度（骨架）
  //   ★WP1：新增 T_CLEAR（清本窗所用面）—— 必须在 T_EVT 之前完成，
  //     因为累加引擎是 RMW（读改写），scratch 必须先为零。
  typedef enum logic [2:0] {T_IDLE, T_EVT, T_SCANQUANT, T_LDR, T_DONE, T_DRAIN, T_CLEAR} top_e;
  top_e tstate;

  // 排空完成脉冲（同时也是"中止生效"脉冲）：处于排空态 + AXI 主口无在途事务 + 有待中止请求
  assign abort_fire = (tstate == T_DRAIN) && drain_ok && abort_pending;

  logic busy, ev_done, quant_done, ldr_done;
  logic pingpong;              // 0: 本轮用 scratch A，1: 用 scratch B
  // ping-pong：本窗所用面（引擎累加与扫描量化必须同面）；T_LDR 完成时翻转 → 下一窗换面，
  // 使 PS 可在下一窗处理期间读取上一窗结果（双缓冲语义）。
  assign scratch_cur = pingpong ? scratch_b_addr : scratch_a_addr;

  // 注：中止/看门狗的清理必须是**同步**清零（在时钟沿完成）：
  //   abort_fire 是组合脉冲；若用 dp_reset_n 异步复位状态机，tstate 会在同一时间步内离开
  //   T_DRAIN 使 abort_fire 消失，时钟域的 abort_pending 永远等不到清除沿
  //   （实测缺陷：中止后 abort_pending 残留 → 下一窗收尾进 T_DRAIN 被误判为中止、无 irq）。
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      tstate   <= T_IDLE;
      pingpong <= 1'b0;
      st_status<= 32'h0;
    end else if (!dp_reset_n) begin          // 中止/看门狗：同步清（数据通路仍走 dp_reset_n 异步复位）
      tstate   <= T_IDLE;
      pingpong <= 1'b0;
      st_status<= 32'h0;
      clr_started <= 1'b0;                  // ★§108：复位（不变式 6）
    end else begin
      case (tstate)
        T_IDLE: if (start_pulse) begin
          st_status <= 32'h1;                 // BUSY
          clr_started <= 1'b0;                // ★§108：新一轮清零的"已启动"标志复位
          // ★WP1：先清本窗面（scratch 是 RMW 累加，必须先零）再进事件阶段
          if (clear_en) tstate <= T_CLEAR;
          else          tstate <= T_EVT;
        end
        // ---- T_CLEAR：清本窗所用面（scratch_cur）----
        //   ★ 必须等主口排空（mux_outstanding==0，含清零写的 B 回收）才进 T_EVT：
        //     否则清零的写还在从设备侧在途，会**晚于**事件累加落地 ⇒ 覆盖新值
        //     （实测：voxel_q12 有 8589 B 差异，期望非 0 而实际为 0）。
        //   ★§108：还必须 `clr_started` —— 否则窗 n+1 进来就看到窗 n 残留的 done=1 立即放行。
        T_CLEAR: begin
          if (clr_busy) clr_started <= 1'b1;
          if (clr_done && clr_started && (mux_outstanding == 32'd0)) tstate <= T_EVT;
        end
        T_EVT: if (ev_done) begin
          st_status[1] <= 1'b1;                  // EVENT_DONE（阶段结束时置位，供 app 打点）
          tstate <= T_SCANQUANT;
        end
        T_SCANQUANT: begin
          if (scan_done_w) st_status[4] <= 1'b1;      // SCAN_DONE
          if (quant_done) begin
            st_status[5] <= 1'b1;                     // QUANT_DONE
            tstate <= T_LDR;
          end
        end
        T_LDR: if (ldr_done || !flags[`FLAG_LDR_ENABLE])
          tstate    <= T_DRAIN;               // 先排空 AXI 在途事务，再收尾/切面
        T_DRAIN: if (drain_ok) begin
          if (abort_pending) tstate <= T_IDLE;           // 中止：abort_fire 那拍已复位数据通路
          else begin
            tstate   <= T_DONE;
            pingpong <= ~pingpong;            // 排空完成后才切 scratch（避免在途事务跨窗写旧面）
          end
        end
        T_DONE: begin
          // ★WP1：bit6 = 本窗清零完成（合并进整体赋值，否则会被清掉）
          st_status <= 32'hE | (32'(clear_done_r) << 6);   // {PAIR_READY, LDR_DONE, EVENT_DONE} + bit6 CLEAR_DONE
          tstate    <= T_IDLE;
        end
        default: tstate <= T_IDLE;
      endcase
      // 优雅中止优先级最高：任何状态收到 SOFT_RESET/ABORT → 立即进入排空态（覆盖上面的转移）
      if (soft_reset_pulse | abort_pulse) tstate <= T_DRAIN;
    end
  end

  assign busy     = (tstate != T_IDLE);

  // ★WP1：事件阶段启动脉冲（组合）
  //   不清零时 = start_pulse（与改前**逐拍一致**）；
  //   清零时 = 清零彻底完成（且主口已排空）的那一拍 ⇒ 事件阶段**不与清零并发写 scratch**
  //   （否则清零会覆盖刚累加的值：实测 voxel_q12 差 8589 B）。
  // ★§122【根因修复】必须加 `clr_started`，否则窗 n+1 在进 T_CLEAR 的第一拍就看到
  //   窗 n 残留的 clr_done=1（电平）+ mux_outstanding=0 ⇒ evt_start 立即拉高
  //   ⇒ 事件累加与清零**并发** ⇒ 清零把刚累加的值覆盖成 0。
  //   证据：窗0 三份全 PASS（clr_done 初值 0），窗1 的 event_int8 MISMATCH 2097、
  //        ABSPROBE 显示窗1 的量化输入整拍为 0、sc_gnt_hi=208606（累加确实执行了）。
  //   §108 只给 T_CLEAR 的**退态**（:310）加了 clr_started，漏了这里的 **evt_start** ——
  //   退态被守住但启动没被守住，两者差了一个状态位。
  assign evt_start = clear_en ? ((tstate == T_CLEAR) && clr_started && clr_done && (mux_outstanding == 32'd0))
                              : start_pulse;

  // ---------------------------------------------------------------- 事件通路
  logic        ev_rd_req, ev_rd_valid, ev_rd_last, ev_rd_ready;
  logic        ev_rd_ack;                // ★WP2：主口受理应答
  logic        ev_ready;                   // 事件流背压（目标引擎空闲；赋值见引擎区）
  logic [63:0] ev_rd_addr;
  logic [31:0] ev_rd_beats;
  logic [M_AXI_DATA_WIDTH-1:0] ev_rd_data;

  // ============================================================================
  // DataMover#1（EV 事件读：MM2S）—— 替代 u_axi_mux 的 EV 分支
  //   ★为什么这么做：EV 读是最大的性能项（58.2 ms）。手写的 AXI 读机受限于
  //     EV_SEG=8 拍/burst + ifq_empty 门控（一次仅 1 笔在飞）；
  //     DataMover 的 burst 上限 64 拍、命令 FIFO 深 4 ⇒ 天然多笔在飞。
  //   ★BTT 只有 16 位（实测）⇒ 3.2 MB 需分 ≥49 条命令，由 dm_cmd_seq 完成。
  // ============================================================================
  logic              dm_ev_start;          // 1 拍脉冲：发起一次 EV 读
  logic              ev_rd_sent;          // ★EV 读请求已受理（命令已发出）标志
  logic [63:0]       dm_ev_base;
  logic [31:0]       dm_ev_bytes;
  logic              dm_ev_busy, dm_ev_done;
  logic [31:0]       dm_ev_cmd_issued, dm_ev_bytes_issued;

  // 命令 AXIS（→ DataMover 的 s_axis_mm2s_cmd）
  logic              dm_ev_cmd_tvalid, dm_ev_cmd_tready;
  logic [71:0]       dm_ev_cmd_tdata;

  // 数据 AXIS（← DataMover 的 m_axis_mm2s）
  logic [M_AXI_DATA_WIDTH-1:0] dm_ev_m_tdata;
  logic [M_AXI_DATA_WIDTH/8-1:0] dm_ev_m_tkeep;
  logic              dm_ev_m_tlast, dm_ev_m_tvalid, dm_ev_m_tready;

  // 状态 AXIS
  logic [7:0]        dm_ev_sts_tdata;
  logic              dm_ev_sts_tvalid;

  // AXI4 读主口（→ m_axi_ev_*）
  logic [31:0]       dm_ev_araddr;
  logic [7:0]        dm_ev_arlen;
  logic [2:0]        dm_ev_arsize;
  logic [1:0]        dm_ev_arburst;
  logic              dm_ev_arvalid, dm_ev_arready;
  logic [M_AXI_DATA_WIDTH-1:0] dm_ev_rdata;
  logic [1:0]        dm_ev_rresp;
  logic              dm_ev_rlast, dm_ev_rvalid, dm_ev_rready;

  // EV 读段内拍计数：DataMover 的 TLAST 只在整帧末尾（EOF）置位，
  // 而 evt_reader 需要的是"本次 rd_req 段的最后一拍"
  logic [31:0]       dm_ev_seg_beats_left;
  logic              dm_ev_seg_active;

  // ============================================================================
  // DataMover#2（APS 行读：MM2S）
  //   ★与 EV 的差别：ldr_path 的 rd_req 是**电平型**（rd_hold，保持到首个 rd_valid），
  //     没有 ack 输入 ⇒ 这里同样取上升沿触发一次命令，避免重复发起。
  // ============================================================================
  logic              dm_aps_start;
  logic              dm_aps_sent;           // ★APS 读请求已受理（命令已发出）标志
  logic              ldr_rd_ready;         // ★ldr_path 背压口
  logic              ldr_rd_req_q;
  logic [63:0]       dm_aps_base;
  logic [31:0]       dm_aps_bytes;
  logic              dm_aps_busy, dm_aps_done;
  logic [31:0]       dm_aps_cmd_issued, dm_aps_bytes_issued;

  logic              dm_aps_cmd_tvalid, dm_aps_cmd_tready;
  logic [71:0]       dm_aps_cmd_tdata;

  logic [M_AXI_DATA_WIDTH-1:0] dm_aps_m_tdata;
  logic [M_AXI_DATA_WIDTH/8-1:0] dm_aps_m_tkeep;
  logic              dm_aps_m_tlast, dm_aps_m_tvalid, dm_aps_m_tready;

  logic [7:0]        dm_aps_sts_tdata;
  logic              dm_aps_sts_tvalid;

  logic [31:0]       dm_aps_araddr;
  logic [7:0]        dm_aps_arlen;
  logic [2:0]        dm_aps_arsize;
  logic [1:0]        dm_aps_arburst;
  logic              dm_aps_arvalid, dm_aps_arready;
  logic [M_AXI_DATA_WIDTH-1:0] dm_aps_rdata;
  logic [1:0]        dm_aps_rresp;
  logic              dm_aps_rlast, dm_aps_rvalid, dm_aps_rready;

  logic [31:0]       dm_aps_seg_beats_left;
  logic              dm_aps_seg_active;
  logic        ev_valid, ev_p;
  logic [15:0] ev_x, ev_y;
  logic [63:0] ev_t;
  logic [31:0] accepted, dropped;
  logic        order_err, bus_ovf;
  logic        ev_reader_done;

  evt_reader #(.DATA_W(M_AXI_DATA_WIDTH)) u_evt_reader (
    .clk(clk), .reset_n(dp_reset_n),
    .start(evt_start), .evt_addr(evt_addr), .rec_count(rec_count),   // ★WP1：清零结束后才启动
    .window_end(win_end_eff), .window_us(window_us),
    .roi_x0(roi_x0), .roi_y0(roi_y0), .out_w(`EFHI_OUT_W), .out_h(`EFHI_OUT_H),
  .hot_en(hot_en_r), .hot_xy0(hot0_r), .hot_xy1(hot1_r),
  .hot_xy2(hot2_r), .hot_xy3(hot3_r),
    .rd_req(ev_rd_req), .rd_addr(ev_rd_addr), .rd_beats(ev_rd_beats),
    .rd_ack(ev_rd_ack),   // ★WP2：请求保持电平直到主口受理
    .rd_data(ev_rd_data), .rd_valid(ev_rd_valid), .rd_last(ev_rd_last), .rd_ready(ev_rd_ready),
    .ev_valid(ev_valid), .ev_ready(ev_ready),
    .ev_x(ev_x), .ev_y(ev_y), .ev_p(ev_p), .ev_t(ev_t), .ev_bin_hint(),
    .accepted(accepted), .dropped(dropped), .drop_roi(drop_roi), .hot_drop(evt_hot_drop), .order_err(order_err), .bus_ovf(bus_ovf),
    .done(ev_reader_done),
    // ★§168 上板定位调试观测（只读）
    .dbg_t0(evt_dbg_t0), .dbg_t1(evt_dbg_t1),
    .dbg_first_t(evt_dbg_first_t), .dbg_first_xy(evt_dbg_first_xy),
    .dbg_flags(evt_dbg_flags)
  );

  // ---------------- 时间差与 Q12 权重（单 lane，与 evt_reader 每拍 1 事件对齐）
  logic [13:0] dt_us;
  logic [2:0]  q_bin_l;
  logic [12:0] q_wl;
  logic [11:0] q_wr;
  logic        q_lane_valid;

  // v2 语义：寄存器承载的是窗**终点** t_end ⇒ 斜坡零点 t0 = t_end − T（由 IP 自算 ✓）
  // ★ center 口径：center = exposure_end − ((span+1)>>1)，win_end = center + T/2
  assign exp_center   = exp_end_r - 64'((frame_span_r + 32'd1) >> 1);
  assign win_end_eff  = flags[6] ? (exp_center + 64'(window_us >> 1)) : window_end;
  wire [63:0] win_t0 = win_end_eff - 64'(window_us);
  assign dt_us = 14'(ev_t - win_t0);            // ≤ T（合法 T ≤ 10000，14 bit 内）

  // K_Q 按 WINDOW_US 二选一（合法值 5000 / 10000，非法写由 ctrl_regs 拒绝并置 cfg_err）
  logic [29:0] k_q_sel;
  always_comb begin
    if (window_us == `EFHI_T_5MS) k_q_sel = `EFHI_KQ_5MS;
    else                          k_q_sel = `EFHI_KQ_10MS;
  end

  q12_weight #(.LANES(1)) u_q12 (
    .clk(clk), .reset_n(dp_reset_n), .valid(ev_valid),
    .dt_us_flat(dt_us), .t_us(16'(window_us)),
    .k_q(k_q_sel), .k_shift(`KQ_SHIFT_B),
    .bin_l_flat(q_bin_l), .w_l_flat(q_wl), .w_r_flat(q_wr), .lane_valid(q_lane_valid)
  );

  // ---------------------------------------------------------------- 扫描/量化（scan 读 + 输出写，均经 axi_master_mux）
  logic [31:0] absmax_v, out_bytes_v;
  logic        quant_busy, quant_done_p, quant_clip;
  logic        scan_rd_req, scan_rd_valid, scan_rd_last, scan_rd_ack;
  logic [63:0] scan_rd_addr;
  logic [31:0] scan_rd_beats;
  logic [M_AXI_DATA_WIDTH-1:0] scan_rd_data;
  logic        abs_wr_req, abs_wr_gnt, abs_wr_done;
  logic [63:0] abs_wr_addr;
  logic [M_AXI_DATA_WIDTH-1:0]   abs_wr_data;
  logic [M_AXI_DATA_WIDTH/8-1:0] abs_wr_strb;

  absmax_quant #(.DATA_W(M_AXI_DATA_WIDTH)) u_absmax_quant (
    .clk(clk), .reset_n(dp_reset_n),
    .start(ev_done),
    .scratch_base(scratch_cur),              // ping-pong：与引擎同面
    .out_addr(event_out_addr),
    .elem_count(`EFHI_SCRATCH_BYTES / 4),
    .legacy_round(flags[`FLAG_LEGACY_ROUND]),
    .rd_req(scan_rd_req), .rd_addr(scan_rd_addr), .rd_beats(scan_rd_beats), .rd_ack(scan_rd_ack),
    .rd_data(scan_rd_data), .rd_valid(scan_rd_valid), .rd_last(scan_rd_last),
    .wr_req(abs_wr_req), .wr_addr(abs_wr_addr), .wr_data(abs_wr_data), .wr_strb(abs_wr_strb),
    .wr_gnt(abs_wr_gnt), .wr_done(abs_wr_done),
    .absmax(absmax_v), .out_bytes(out_bytes_v), .busy(quant_busy), .done(quant_done_p), .scan_done(scan_done_w), .clip_seen(quant_clip)
  );

  // ---------------------------------------------------------------- LDR 通路（APS → ROI 裁剪 + 颜色重排）
  logic        ldr_start, ldr_busy, ldr_done_p;
  logic        ldr_rd_req, ldr_rd_last;
  logic [63:0] ldr_rd_addr;
  logic [15:0] ldr_rd_bytes;
  logic [M_AXI_DATA_WIDTH-1:0]   aps_rd_data;
  logic        aps_rd_valid, aps_rd_last;
  logic        ldr_wr_req, ldr_wr_gnt, ldr_wr_done;
  logic [63:0] ldr_wr_addr;
  logic [M_AXI_DATA_WIDTH-1:0]   ldr_wr_data;
  logic [M_AXI_DATA_WIDTH/8-1:0] ldr_wr_strb;

  ldr_path #(.DATA_W(M_AXI_DATA_WIDTH)) u_ldr (
    .clk(clk), .reset_n(dp_reset_n),
    .start(ldr_start),
    .aps_base(aps_addr), .aps_stride(aps_stride),
    .roi_x0(roi_x0), .roi_y0(roi_y0),
    .out_w(`EFHI_OUT_W), .out_h(`EFHI_OUT_H),
    .input_bgr(flags[`FLAG_INPUT_BGR]),
    .ldr_enable(flags[`FLAG_LDR_ENABLE]),
    .resize_en(flags[`FLAG_RESIZE3X3]),
    .out_addr(ldr_out_addr),
    .rd_req(ldr_rd_req), .rd_addr(ldr_rd_addr), .rd_bytes(ldr_rd_bytes),
    .rd_ready(ldr_rd_ready),   // ★背压：→ DataMover#2 的 m_tready
    .rd_data(aps_rd_data), .rd_valid(aps_rd_valid), .rd_last(aps_rd_last),
    .wr_req(ldr_wr_req), .wr_addr(ldr_wr_addr), .wr_data(ldr_wr_data), .wr_strb(ldr_wr_strb),
    .wr_gnt(ldr_wr_gnt), .wr_done(ldr_wr_done),
    .row_idx(), .busy(ldr_busy), .done(ldr_done_p),
      .dbg_r0_beats(ldr_dbg_r0), .dbg_r1_beats(ldr_dbg_r1), .dbg_r1_addr(ldr_dbg_r1a),
      .dbg_col_a(ldr_dbg_col_a), .dbg_col_b(ldr_dbg_col_b), .dbg_sum(ldr_dbg_sum)
  );

  // LDR 阶段启动脉冲（进入 T_LDR 的首拍）
  //   ★PRL 备注：并行版曾改为 start_pulse 触发（默认延迟档 −5.5%、ldr 相位→2、三份 PASS），
  //   但 B_LAT≥20 时 voxel/event 不一致（ldr_u8 PASS ⇒ 问题在量化器写路径，不是 LDR）⇒ 暂收回，
  //   待"每源独立在途计数 + 量化器 WQ 按源回收"完成后再打开。见台账 §13。
  logic ldr_started;
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin
      ldr_started <= 1'b0;
      ldr_start   <= 1'b0;
    end else begin
      ldr_start <= 1'b0;
      if (start_pulse) begin
        ldr_start   <= flags[`FLAG_LDR_ENABLE];
        ldr_started <= 1'b1;
      end else if (tstate == T_IDLE) begin
        ldr_started <= 1'b0;
      end
    end
  end

  // 输出写通道复用（量化 / LDR 共用 mux 的单一 OUT 写口）
  //   ⚠ 两点必须同时成立（延迟注入实测：R=B=3 拍会挂死）：
  //     1) 请求源必须按"当前阶段"选（mux 用 out_req_seen 做边沿检测，请求源中途换人会死锁）；
  //     2) 完成信号在 **B 响应**才回来、可能晚于阶段切换，且允许多笔在途
  //        ⇒ 不能按"当前 phase"路由 done，必须按 grant 时刻记录的 owner 队列回收。
  //     配合下方"静默切换"护栏（阶段切换等量化写排空），避免切阶段后请求被饿死。
  wire ldr_phase = (tstate == T_LDR);
  // ★WP1：输出写改为**三源请求级仲裁**（量化 / LDR / 清零），并在授权时记录**真实来源**。
  //   清零只在 T_CLEAR 阶段发生（此时 LDR/量化都没启动），故优先级 clear > ldr > quant。
  localparam logic [1:0] SRC_QUANT = 2'd0, SRC_LDR = 2'd1, SRC_CLR = 2'd2;
  // ★PRL：输出写源改为**请求驱动的锁存**，且**切源必须插 1 拍空闲**。
  //   为什么必须插空闲：mux 用 `out_req_seen` 做请求边沿检测，只有 `out_wr_req` 真正拉低过
  //   才会复位。若两个源"前一个刚撤、后一个立刻拉高"，req 全程为高 ⇒ 新源的请求被当成
  //   "上一笔"⇒ 永不授权（B 延迟下实测直接把写归属搞错，A/S 档 PASS<3）。
  logic [1:0] out_src_q;                 // 当前呈现的源
  logic [1:0] out_src_nxt;               // 想切换到的源
  logic       out_sw;                    // 需要切源
  logic       out_gap;                   // 切源的空闲拍（强制 req=0）
  // ★§86：native 时 CLEAR **不参与** AXI 三源仲裁（改由 u_mux_ui 的 out_wr_* 承担）；
  //   SCRATCH_NATIVE=0 时 clr_wr_req_arb == clr_wr_req ⇒ 与基线逐拍等价。
  wire        clr_wr_req_arb = SCRATCH_NATIVE ? 1'b0 : clr_wr_req;
  wire        out_any_req = clr_wr_req_arb | ldr_wr_req | abs_wr_req;
  // 目标源选择（clear > ldr > quant），仅取"有请求"的源
  always_comb begin
    if (clr_wr_req_arb)      out_src_nxt = SRC_CLR;
    else if (ldr_wr_req)     out_src_nxt = SRC_LDR;
    else                     out_src_nxt = SRC_QUANT;
  end
  // 当前源还有请求就不用切；已无请求才切（并插 1 拍空闲）
  wire cur_has_req = (out_src_q == SRC_CLR)   ? clr_wr_req_arb
                   : (out_src_q == SRC_LDR)   ? ldr_wr_req : abs_wr_req;
  assign out_sw = out_any_req && !cur_has_req;
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin
      out_src_q <= SRC_QUANT;
      out_gap   <= 1'b0;
    end else if (!out_any_req) begin
      out_gap   <= 1'b0;                   // 全空闲 ⇒ 无空闲拍需求
    end else if (out_gap) begin
      out_src_q <= out_src_nxt;            // 空闲拍结束：真正切源
      out_gap   <= 1'b0;
    end else if (out_sw) begin
      out_gap   <= 1'b1;                   // 先插 1 拍 req=0
    end
  end
  wire [1:0] mux_out_src = out_src_q;
  wire        mux_out_req_raw = out_gap ? 1'b0
                              : (out_src_q == SRC_CLR) ? clr_wr_req_arb
                              : (out_src_q == SRC_LDR) ? ldr_wr_req : abs_wr_req;
  wire [63:0] mux_out_addr = (out_src_q == SRC_CLR) ? clr_wr_addr
                           : (out_src_q == SRC_LDR) ? ldr_wr_addr : abs_wr_addr;
  wire [M_AXI_DATA_WIDTH-1:0]   mux_out_data = (out_src_q == SRC_LDR) ? ldr_wr_data : abs_wr_data;
  wire [M_AXI_DATA_WIDTH/8-1:0] mux_out_strb = (out_src_q == SRC_LDR) ? ldr_wr_strb : abs_wr_strb;
  // ★WP1：清零走多拍 burst（全零模式）；其余源保持单拍 ⇒ 既有行为逐位不变
  wire [7:0] mux_out_beats = (out_src_q == SRC_CLR) ? clr_wr_beats : 8'd1;
  wire       mux_out_zero  = (out_src_q == SRC_CLR) ? clr_wr_zero  : 1'b0;
  logic       mux_out_gnt, mux_out_done;
  localparam int OUTW_D = 16;                       // owner 队列深度（与 mux 写上下文 FIFO 同量级）
  logic [1:0]  out_owner_q [0:OUTW_D-1];            // push = grant（记**真实来源**）
  logic [3:0]  owp, orp;                            // pop = done（与 mux 写上下文 FIFO 同序）
  // ★WP3-2：owner 队列改为**计数式**判空/判满。
  //   原实现 `empty = (owp == orp)` 是组合量，而 push(owp)/pop(orp) 同沿更新 ⇒
  //   "本拍有 push 但判为空"时同一拍的 done 会被丢弃 ⇒ 少弹一次 ⇒ 残留一条
  //   ⇒ out_owner_empty 恒假 ⇒ ldr_done/quant_done 被门控 ⇒ 阶段挂死。
  //   计数式没有这个歧义（与 mux 写上下文 FIFO 采用计数式的原因相同）。
  logic [4:0]  owner_cnt;                            // 0..OUTW_D
  wire out_owner_empty = (owner_cnt == 5'd0);
  wire out_owner_full  = (owner_cnt == 5'(OUTW_D));
  // owner 队列满时不再向 mux 发请求 ⇒ "gnt ⇒ 必有空位" ⇒ push/pop 永不偏移
  wire mux_out_req     = mux_out_req_raw && !out_owner_full;
  // "本次 done 是否对应队首条目"：用**计数**判断（不能用 (owp==orp) 组合判空：若本拍同时
  //   发生 push，合法的 done 会被误判为孤儿而丢弃 ⇒ 残留一条 ⇒ 阶段挂死）
  wire out_pop = mux_out_done && (owner_cnt != 5'd0);
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin
      owp <= 4'd0;
      orp <= 4'd0;
      owner_cnt <= 5'd0;
    end else begin
      if (mux_out_gnt) begin                       // 请求侧已按 out_owner_full 门控 ⇒ gnt 必有空位
        out_owner_q[owp] <= mux_out_src;           // ★ 记真实来源（不再用阶段推断）
        owp <= owp + 4'd1;
      end
      if (out_pop) orp <= orp + 4'd1;
      // 计数式占用：同拍 push+pop ⇒ 净变化 0（不会漏弹）
      case ({mux_out_gnt, out_pop})
        2'b10:   owner_cnt <= owner_cnt + 5'd1;
        2'b01:   owner_cnt <= owner_cnt - 5'd1;
        default: ;                                 // 同拍或都没有 ⇒ 不变
      endcase
    end
  end
  assign ldr_wr_gnt  = mux_out_gnt && (mux_out_src == SRC_LDR);
  assign abs_wr_gnt  = mux_out_gnt && (mux_out_src == SRC_QUANT);
  // ★§86：CLEAR 的 gnt/done 按模式静态选源
  //   SCRATCH_NATIVE=0：CLEAR 走 u_mux_axi 的三源仲裁（基线行为，逐拍等价）
  //   SCRATCH_NATIVE=1：CLEAR 走 u_mux_ui（scratch 在 PL DDR）
  // ★§119【方案 B】CLEAR 在 native 下改用 **done（真完成/数据落地）** 而非 gnt（posted 受理）：
  //   原接 clr_wr_gnt_ui 时，mig_ui_master 用 posted 语义（命令被接受即 ack）
  //   ⇒ 2344 笔写请求在 73.6 µs 内全部塞进 MIG 队列，T_CLEAR 提前退出，
  //     这 9.6 MB 的写继续在 MIG 内部执行，与 T_EVT 的 EV 读/SC 写抢 PL DDR
  //   ⇒ 实测 T_EVT 22.75→50.08 ms、T_SCANQUANT 6.28→48.19 ms、总 32.2→98.3 ms。
  //   改接 done 后每笔等数据真正落地才发下一笔（约 3.0~3.2 ms/9.6 MB），
  //   T_CLEAR 时间回到物理合理值，后续两个阶段不再被清零抢带宽。
  assign clr_wr_gnt  = SCRATCH_NATIVE ? clr_wr_done_ui
                                     : (mux_out_gnt && (mux_out_src == SRC_CLR));
  assign ldr_wr_done = out_pop ? (out_owner_q[orp] == SRC_LDR)  : 1'b0;
  assign abs_wr_done = out_pop ? (out_owner_q[orp] == SRC_QUANT): 1'b0;
  assign clr_wr_done = SCRATCH_NATIVE ? clr_wr_done_ui
                                      : (out_pop ? (out_owner_q[orp] == SRC_CLR) : 1'b0);

  logic                          ui_rd_req, ui_rd_ack, ui_rd_valid, ui_rd_last, ui_rd_ready;
  logic [M_AXI_ADDR_WIDTH-1:0]   ui_rd_addr, ui_wr_addr;
  //  ★§159 第 1 步：读侧 beats 8 -> 20（写侧不变）
  logic [19:0]                   ui_rd_beats;
  logic [7:0]                    ui_wr_beats;
  logic [M_AXI_DATA_WIDTH-1:0]   ui_rd_data, ui_wr_data;
  logic [M_AXI_DATA_WIDTH/8-1:0] ui_wr_strb;
  logic                          ui_wr_req, ui_wr_valid, ui_wr_ack, ui_wr_ready;
  logic                          ui_wr_last, ui_wr_commit;
  // ---------------------------------------------------------------- AXI 主口仲裁
  // ★§82：静态分层所需的中间信号（必须在例化前声明，否则 ModelSim 隐式声明冲突）
  //   _axi 后缀 = 恒 AXI 实例（u_mux_axi）的输出；_ui 后缀 = ui 实例（u_mux_ui）的输出。
  //   最终由文件末尾的 parameter 三目选源，综合期折叠。
  logic [31:0] sc_rdata_lo_axi, sc_rdata_hi_axi;
  logic        sc_rd_val_axi, sc_done_axi, sc_gnt_axi;
  logic [1:0]  sc_rd_val_tag_axi, sc_done_tag_axi;
  logic        scan_rd_ack_axi, scan_rd_valid_axi, scan_rd_last_axi;
  logic [M_AXI_DATA_WIDTH-1:0] scan_rd_data_axi;
  logic        ui_rd_req_axi, ui_wr_req_axi, ui_wr_valid_axi, ui_wr_last_axi;
  logic        ui_rd_ready_axi;            // output dummy（纯 AXI 实例不接 ui 桥）
  logic [M_AXI_ADDR_WIDTH-1:0] ui_rd_addr_axi, ui_wr_addr_axi;
  //  ★§159：读侧 20 位（u_axi_mux 的 ui_rd_* 端口恒存在，即使 USE_NATIVE_PL=0）
  logic [19:0] ui_rd_beats_axi;
  logic [7:0]  ui_wr_beats_axi;
  logic [M_AXI_DATA_WIDTH-1:0] ui_wr_data_axi;
  logic [M_AXI_DATA_WIDTH/8-1:0] ui_wr_strb_axi;

  logic [31:0] sc_rdata_lo_ui, sc_rdata_hi_ui;
  logic        sc_rd_val_ui, sc_done_ui, sc_gnt_ui;
  logic [1:0]  sc_rd_val_tag_ui, sc_done_tag_ui;
  logic        scan_rd_ack_ui, scan_rd_valid_ui, scan_rd_last_ui;
  logic [M_AXI_DATA_WIDTH-1:0] scan_rd_data_ui;

  // ============================================================================
  // DataMover#1：EV 事件读（替代 u_axi_mux 的 EV 分支）
  // ============================================================================

  // ★用"已受理"标志而不是上升沿：rd_req 是**电平型**（保持到 ack）。
  //   若用上升沿检测，busy 期间拉高的 rd_req 会让 req_q 变 1 ⇒ start 永远为 0
  //   ⇒ 死锁（实测隐患，EV 因一次读完而侥幸未触发，APS 必然触发）。
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) ev_rd_sent <= 1'b0;
    else if (!ev_rd_req)                              ev_rd_sent <= 1'b0;  // 请求已撤 ⇒ 复位
    else if (dm_ev_cmd_tvalid && dm_ev_cmd_tready)    ev_rd_sent <= 1'b1;  // 命令已发出 ⇒ 已受理
  end
  assign dm_ev_start = ev_rd_req & ~ev_rd_sent & ~dm_ev_busy;

  // 受理应答（1 拍脉冲：dm_ev_start 只在命令发出的那一拍为 1）
  assign ev_rd_ack = dm_ev_start;

  assign dm_ev_base  = ev_rd_addr;
  assign dm_ev_bytes = {ev_rd_beats[26:0], 5'b0};    // beats × 32 B

  dm_cmd_seq #(
    .ADDR_W (32),
    .MAX_BTT(65535),
    .TAG_W  (4)
  ) u_dm_ev_cmd (
    .clk         (clk),
    .reset_n     (dp_reset_n),
    .start       (dm_ev_start),
    .base        (dm_ev_base[31:0]),
    .bytes       (dm_ev_bytes),
    .tag         (4'h1),
    .busy        (dm_ev_busy),
    .done        (dm_ev_done),
    .cmd_tdata   (dm_ev_cmd_tdata),
    .cmd_tvalid  (dm_ev_cmd_tvalid),
    .cmd_tready  (dm_ev_cmd_tready),
    .cmd_issued  (dm_ev_cmd_issued),
    .bytes_issued(dm_ev_bytes_issued)
  );

  // ---- DataMover 本体：仿真用行为模型，综合用真 IP ----
`ifdef NATIVE_SIM
`ifdef USE_REAL_DM
  axi_datamover_mm2s u_dm_ev (          // ★NATIVE_SIM + USE_REAL_DM ⇒ 真 IP
`else
  axi_datamover_model #(
    .DATA_W(M_AXI_DATA_WIDTH), .ADDR_W(32), .BTT_W(16), .MAX_BURST(64)
  ) u_dm_ev (
`endif
`else
  axi_datamover_mm2s u_dm_ev (   // ← 综合路径：Xilinx axi_datamover(MM2S) 的简化外壳
`endif
    .clk        (clk),
    .rstn       (dp_reset_n),
    .cmd_tdata  (dm_ev_cmd_tdata),
    .cmd_tvalid (dm_ev_cmd_tvalid),
    .cmd_tready (dm_ev_cmd_tready),
    .m_tdata    (dm_ev_m_tdata),
    .m_tkeep    (dm_ev_m_tkeep),
    .m_tlast    (dm_ev_m_tlast),
    .m_tvalid   (dm_ev_m_tvalid),
    .m_tready   (dm_ev_m_tready),
    .sts_tdata  (dm_ev_sts_tdata),
    .sts_tvalid (dm_ev_sts_tvalid),
    .sts_tready (1'b1),
    .araddr     (dm_ev_araddr),
    .arlen      (dm_ev_arlen),
    .arsize     (dm_ev_arsize),
    .arburst    (dm_ev_arburst),
    .arvalid    (dm_ev_arvalid),
    .arready    (dm_ev_arready),
    .rdata      (dm_ev_rdata),
    .rresp      (dm_ev_rresp),
    .rlast      (dm_ev_rlast),
    .rvalid     (dm_ev_rvalid),
    .rready     (dm_ev_rready)
  );

  // ---- m_axi_ev_* 端口：读侧由 DataMover 驱动，写侧恒空 ----
  //   ★bready 必须为 1：接 0 会让从设备永远无法完成应答，SmartConnect 侧超时
  assign m_axi_ev_awid    = '0;
  assign m_axi_ev_awaddr  = '0;
  assign m_axi_ev_awlen   = 8'd0;
  assign m_axi_ev_awsize  = 3'd5;
  assign m_axi_ev_awburst = 2'b01;
  assign m_axi_ev_awvalid = 1'b0;
  assign m_axi_ev_wdata   = '0;
  assign m_axi_ev_wstrb   = '0;
  assign m_axi_ev_wlast   = 1'b0;
  assign m_axi_ev_wvalid  = 1'b0;
  assign m_axi_ev_bready  = 1'b1;

  assign m_axi_ev_arid    = '0;        // DataMover 无 ID 输出，由 SmartConnect 展开
  assign m_axi_ev_araddr  = {{(M_AXI_ADDR_WIDTH-32){1'b0}}, dm_ev_araddr};
  assign m_axi_ev_arlen   = dm_ev_arlen;
  assign m_axi_ev_arsize  = dm_ev_arsize;
  // ★★§168（2026-11-02）：ARBURST 必须显式给 INCR(2'b01)。
  //   实测（整板 TB，+PSVIP_PROBE）：`axi_datamover` 的 m_axi_mm2s_arburst 输出
  //   在仿真模型里是 2'b00(**FIXED**)，SmartConnect 收到 FIXED 后**不转发**，
  //   直接在 SI 侧回 DECERR（rresp=3）且 RDATA 填 0xDEC0DEE3
  //   ⇒ IP 收到"未初始化垃圾"、ACCEPTED=0。
  //   证据链：`[smc] AR hs: burst=0` / `M00_ARVALID=0` / `PS saxigp2_arvalid=0`
  //           / `[ev] DM R#0 resp=3 data=0xdec0dee3`；把 ARBURST 强行改成 01
  //           后 M00/PS 立刻有握手（+EV_INCR 对照实验）。
  //   语义上 DataMover 只做 INCR（见 axi_datamover_model.sv:119），
  //   这里显式常量与 axi_master_mux 的主端口做法一致（mux 也是 assign 2'b01）。
  assign m_axi_ev_arburst = 2'b01;
  assign m_axi_ev_arvalid = dm_ev_arvalid;
  assign dm_ev_arready    = m_axi_ev_arready;

  assign dm_ev_rdata      = m_axi_ev_rdata;
  assign dm_ev_rresp      = m_axi_ev_rresp;
  assign dm_ev_rlast      = m_axi_ev_rlast;
  assign dm_ev_rvalid     = m_axi_ev_rvalid;
  assign m_axi_ev_rready  = dm_ev_rready;

  // ---- 数据流 → evt_reader（语义与原 rd_valid/rd_data 一致）----
  assign ev_rd_data     = dm_ev_m_tdata;
  assign ev_rd_valid    = dm_ev_m_tvalid;
  assign dm_ev_m_tready = ev_rd_ready;

  // ---- 段内 TLAST：evt_reader 要的是"本次请求段的最后一拍" ----
  //   DataMover 的 m_tlast 只在整帧 EOF 处置位，不能直接用
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin
      dm_ev_seg_beats_left <= 32'd0;
      dm_ev_seg_active     <= 1'b0;
    end else if (dm_ev_start) begin
      dm_ev_seg_beats_left <= ev_rd_beats;
      dm_ev_seg_active     <= (ev_rd_beats != 32'd0);
    end else if (dm_ev_m_tvalid && dm_ev_m_tready) begin
      if (dm_ev_seg_beats_left <= 32'd1) begin
        dm_ev_seg_beats_left <= 32'd0;
        dm_ev_seg_active     <= 1'b0;
      end else begin
        dm_ev_seg_beats_left <= dm_ev_seg_beats_left - 32'd1;
      end
    end
  end

  assign ev_rd_last = dm_ev_seg_active && (dm_ev_seg_beats_left == 32'd1) && dm_ev_m_tvalid;

  // ============================================================================
  // DataMover#2：APS 行读（MM2S）
  //   ldr_path 的 rd_req 是电平型（rd_hold，保持到首个 rd_valid），无 ack 输入
  //   ⇒ 同样取上升沿触发一次命令
  //   ldr_path **没有 rd_ready 背压输入** ⇒ m_tready 恒 1
  //   （行缓冲 rbeat[6:0] = 128 拍 ≥ 一行 120 拍 ⇒ 无背压是安全的）
  // ============================================================================
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) ldr_rd_req_q <= 1'b0;
    else             ldr_rd_req_q <= ldr_rd_req;
  end
  // ★同 EV：用"已受理"标志（命令已发出）而不是上升沿，避免 busy 期间死锁
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) dm_aps_sent <= 1'b0;
    else if (!ldr_rd_req)                           dm_aps_sent <= 1'b0;
    else if (dm_aps_cmd_tvalid && dm_aps_cmd_tready) dm_aps_sent <= 1'b1;
  end
  assign dm_aps_start = ldr_rd_req & ~dm_aps_sent & ~dm_aps_busy;

  assign dm_aps_base  = ldr_rd_addr;
  assign dm_aps_bytes = {16'd0, ldr_rd_bytes};      // rd_bytes 是 16 位字节数

  dm_cmd_seq #(
    .ADDR_W (32),
    .MAX_BTT(65535),
    .TAG_W  (4)
  ) u_dm_aps_cmd (
    .clk         (clk),
    .reset_n     (dp_reset_n),
    .start       (dm_aps_start),
    .base        (dm_aps_base[31:0]),
    .bytes       (dm_aps_bytes),
    .tag         (4'h2),
    .busy        (dm_aps_busy),
    .done        (dm_aps_done),
    .cmd_tdata   (dm_aps_cmd_tdata),
    .cmd_tvalid  (dm_aps_cmd_tvalid),
    .cmd_tready  (dm_aps_cmd_tready),
    .cmd_issued  (dm_aps_cmd_issued),
    .bytes_issued(dm_aps_bytes_issued)
  );

`ifdef NATIVE_SIM
  axi_datamover_model #(
    .DATA_W(M_AXI_DATA_WIDTH), .ADDR_W(32), .BTT_W(16), .MAX_BURST(64)
  ) u_dm_aps (
`else
  axi_datamover_mm2s u_dm_aps (   // ← 综合路径：Xilinx axi_datamover(MM2S) 的简化外壳
`endif
    .clk        (clk),
    .rstn       (dp_reset_n),
    .cmd_tdata  (dm_aps_cmd_tdata),
    .cmd_tvalid (dm_aps_cmd_tvalid),
    .cmd_tready (dm_aps_cmd_tready),
    .m_tdata    (dm_aps_m_tdata),
    .m_tkeep    (dm_aps_m_tkeep),
    .m_tlast    (dm_aps_m_tlast),
    .m_tvalid   (dm_aps_m_tvalid),
    .m_tready   (dm_aps_m_tready),
    .sts_tdata  (dm_aps_sts_tdata),
    .sts_tvalid (dm_aps_sts_tvalid),
    .sts_tready (1'b1),
    .araddr     (dm_aps_araddr),
    .arlen      (dm_aps_arlen),
    .arsize     (dm_aps_arsize),
    .arburst    (dm_aps_arburst),
    .arvalid    (dm_aps_arvalid),
    .arready    (dm_aps_arready),
    .rdata      (dm_aps_rdata),
    .rresp      (dm_aps_rresp),
    .rlast      (dm_aps_rlast),
    .rvalid     (dm_aps_rvalid),
    .rready     (dm_aps_rready)
  );

  // ---- m_axi_aps_* 端口：读侧由 DataMover 驱动，写侧恒空 ----
  assign m_axi_aps_awid    = '0;
  assign m_axi_aps_awaddr  = '0;
  assign m_axi_aps_awlen   = 8'd0;
  assign m_axi_aps_awsize  = 3'd5;
  assign m_axi_aps_awburst = 2'b01;
  assign m_axi_aps_awvalid = 1'b0;
  assign m_axi_aps_wdata   = '0;
  assign m_axi_aps_wstrb   = '0;
  assign m_axi_aps_wlast   = 1'b0;
  assign m_axi_aps_wvalid  = 1'b0;
  assign m_axi_aps_bready  = 1'b1;

  assign m_axi_aps_arid    = '0;
  assign m_axi_aps_araddr  = {{(M_AXI_ADDR_WIDTH-32){1'b0}}, dm_aps_araddr};
  assign m_axi_aps_arlen   = dm_aps_arlen;
  assign m_axi_aps_arsize  = dm_aps_arsize;
  assign m_axi_aps_arburst = 2'b01;    // ★§168：同 EV 口，DataMover 只做 INCR（仿真模型给 00 会被 SMC 回 DECERR）
  assign m_axi_aps_arvalid = dm_aps_arvalid;
  assign dm_aps_arready    = m_axi_aps_arready;

  assign dm_aps_rdata      = m_axi_aps_rdata;
  assign dm_aps_rresp      = m_axi_aps_rresp;
  assign dm_aps_rlast      = m_axi_aps_rlast;
  assign dm_aps_rvalid     = m_axi_aps_rvalid;
  assign m_axi_aps_rready  = dm_aps_rready;

  // ---- 数据流 → ldr_path ----
  assign aps_rd_data     = dm_aps_m_tdata;
  assign aps_rd_valid    = dm_aps_m_tvalid;
  assign dm_aps_m_tready = ldr_rd_ready;          // ★背压：由 ldr_path 接收态决定

  // ---- 段内 TLAST：本次行读的最后一拍 ----
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin
      dm_aps_seg_beats_left <= 32'd0;
      dm_aps_seg_active     <= 1'b0;
    end else if (dm_aps_start) begin
      dm_aps_seg_beats_left <= (32'(ldr_rd_bytes) + 32'd31) / 32'd32;
      dm_aps_seg_active     <= (ldr_rd_bytes != 16'd0);
    end else if (dm_aps_m_tvalid && dm_aps_m_tready) begin
      if (dm_aps_seg_beats_left <= 32'd1) begin
        dm_aps_seg_beats_left <= 32'd0;
        dm_aps_seg_active     <= 1'b0;
      end else begin
        dm_aps_seg_beats_left <= dm_aps_seg_beats_left - 32'd1;
      end
    end
  end

  assign aps_rd_last = dm_aps_seg_active && (dm_aps_seg_beats_left == 32'd1) && dm_aps_m_tvalid;

`ifndef USE_MUX_SERIAL
  axi_master_mux_multi #(          // 默认：读写双状态机 + EV FIFO4 + SC 2-beat（31.2 ms，实测全绿）
`else
  axi_master_mux #(                // 回退：串行功能基线（+define+USE_MUX_SERIAL 开启）
`endif
    .ADDR_W(M_AXI_ADDR_WIDTH), .DATA_W(M_AXI_DATA_WIDTH), .ID_W(M_AXI_ID_WIDTH)
`ifndef USE_MUX_SERIAL
   // ★§84：本实例**恒为纯 AXI**（原为 SCRATCH_NATIVE，是重构漏改）。
   //   若此处跟随 SCRATCH_NATIVE=1，则本实例内部会合成
   //     r_valid_e = ui_rd_valid | m_axi_rvalid
   //   而它的 ui_rd_valid 是**顶层信号**，由另一个实例 u_mux_ui（USE_NATIVE_PL=1）驱动
   //   ⇒ u_mux_ui 的 SC/SCAN 数据会灌进本实例的记账：
   //       · ifq_beats 递减被 ui 拍子打乱（条目提前出队）
   //       · ev_en 的 `!ui_rd_valid` 把 EV 数据屏蔽掉
   //   实测症状：native 整机 beat_cnt 只到 76139（应 100000）。
   //   置为 1'b0 后，本实例只认 m_axi_rvalid，两条通道彻底隔离。
   //   注：SCRATCH_NATIVE=0 时本值原本就是 0，故 AXI 路径逐拍等价、零影响。
   ,.USE_NATIVE_PL(1'b0)
`endif

) u_axi_mux (
    .clk(clk), .reset_n(dp_reset_n),
    // 事件读
    // ★EV 已改由 DataMover#1（MM2S）承担 ⇒ 本实例不再响应 EV
    //   req 恒 0 防止抢请求；输出空连；ready 恒 1（无数据要收）
    .ev_rd_req(1'b0), .ev_rd_addr('0), .ev_rd_beats('0),
    .ev_rd_ack(),
    .ev_rd_data(), .ev_rd_valid(), .ev_rd_last(),
    .ev_rd_ready(1'b1),
    // scratch RMW（引擎阵列汇聚）
    // ★§82 静态分层：SCRATCH_NATIVE=1 时 SC 类事务全部交给 u_mux_ui（纯 ui 实例），
    //   本实例（恒 USE_NATIVE_PL=0）只服务 EV/APS/OUT。三目在综合期折叠 ⇒
    //   SCRATCH_NATIVE=0 时与改造前**完全等价**（零风险）。
    .sc_req     (SCRATCH_NATIVE ? 1'b0         : acc_rmw_req),
    .sc_addr    (SCRATCH_NATIVE ? '0           : acc_rmw_addr),
    .sc_wdata_lo(SCRATCH_NATIVE ? '0           : eng_rmw_lo),
    .sc_wdata_hi(SCRATCH_NATIVE ? '0           : eng_rmw_hi),
    .sc_word_sel(SCRATCH_NATIVE ? 2'b0         : eng_rmw_sel),
    .sc_rdata_lo(sc_rdata_lo_axi), .sc_rdata_hi(sc_rdata_hi_axi),
    .sc_rd_val  (sc_rd_val_axi),   .sc_done    (sc_done_axi), .sc_gnt(sc_gnt_axi),
    .sc_req_tag (sc_owner[1:0]), .sc_rd_val_tag(sc_rd_val_tag_axi), .sc_done_tag(sc_done_tag_axi),
    // 扫描读
    .scan_rd_req  (SCRATCH_NATIVE ? 1'b0 : scan_rd_req),
    .scan_rd_addr (SCRATCH_NATIVE ? '0   : scan_rd_addr),
    .scan_rd_beats(SCRATCH_NATIVE ? '0   : scan_rd_beats),
    .scan_rd_ack  (scan_rd_ack_axi),
`ifndef USE_MUX_SERIAL
    // ---------------- native 出口
    //   ★§82：本实例恒 USE_NATIVE_PL=0 ⇒ 这些输出恒 0。为避免与 u_mux_ui 同时驱动
    //   顶层 ui_* ，统一接到 _axi 后缀的内部信号（综合后为常量，被优化掉）。
    //   ★§85 全量审查修复：**ui 的 input 也全部断开**。
    //   之前（§82）只把 output 改到 _axi 后缀，input 仍直连顶层 ui_*（由 u_mux_ui 驱动）
    //   ⇒ 两个实例共享同一组 ui 输入；一旦 USE_NATIVE_PL 写错就会互相污染
    //     （§84 的 beat_cnt=76139 就是这么发生的）。
    //   本实例是纯 AXI，ui 输入一律接常量，与 ui 通道**物理无耦合**。
    .ui_rd_req(ui_rd_req_axi), .ui_rd_addr(ui_rd_addr_axi), .ui_rd_beats(ui_rd_beats_axi),
    .ui_rd_ack(1'b0), .ui_rd_data('0), .ui_rd_valid(1'b0),
    .ui_rd_last(1'b0), .ui_rd_ready(ui_rd_ready_axi),   // 注意：ready 是 output
    .ui_wr_req(ui_wr_req_axi), .ui_wr_addr(ui_wr_addr_axi), .ui_wr_beats(ui_wr_beats_axi),
    .ui_wr_valid(ui_wr_valid_axi), .ui_wr_ack(1'b0), .ui_wr_data(ui_wr_data_axi),
    .ui_wr_strb(ui_wr_strb_axi), .ui_wr_last(ui_wr_last_axi),
    .ui_wr_ready(1'b0), .ui_wr_commit(1'b0),
`endif
    .scan_rd_data(scan_rd_data_axi), .scan_rd_valid(scan_rd_valid_axi), .scan_rd_last(scan_rd_last_axi),
    // APS 行读（LDR 通路）
    // ★APS 已改由 DataMover#2（MM2S）承担 ⇒ 本实例不再响应 APS
    .aps_rd_req(1'b0), .aps_rd_addr('0), .aps_rd_bytes('0),
    .aps_rd_data(), .aps_rd_valid(), .aps_rd_last(),
    // 输出写（量化 / LDR 复用）
    .out_wr_req(mux_out_req), .out_wr_addr(mux_out_addr), .out_wr_data(mux_out_data),
    .out_wr_strb(mux_out_strb), .out_wr_gnt(mux_out_gnt), .out_wr_done(mux_out_done),
    .out_wr_beats(mux_out_beats), .out_wr_zero(mux_out_zero),   // ★WP1：清零走多拍 burst（全零）
    .m_axi_awid(m_axi_awid), .m_axi_awaddr(m_axi_awaddr), .m_axi_awlen(m_axi_awlen),
    .m_axi_awsize(m_axi_awsize), .m_axi_awburst(m_axi_awburst), .m_axi_awvalid(m_axi_awvalid),
    .m_axi_awready(m_axi_awready), .m_axi_wdata(m_axi_wdata), .m_axi_wstrb(m_axi_wstrb),
    .m_axi_wlast(m_axi_wlast), .m_axi_wvalid(m_axi_wvalid), .m_axi_wready(m_axi_wready),
    .m_axi_bid(m_axi_bid), .m_axi_bresp(m_axi_bresp), .m_axi_bvalid(m_axi_bvalid), .m_axi_bready(m_axi_bready),
    .m_axi_arid(m_axi_arid), .m_axi_araddr(m_axi_araddr), .m_axi_arlen(m_axi_arlen),
    .m_axi_arsize(m_axi_arsize), .m_axi_arburst(m_axi_arburst), .m_axi_arvalid(m_axi_arvalid),
    .m_axi_arready(m_axi_arready), .m_axi_rid(m_axi_rid), .m_axi_rdata(m_axi_rdata),
    .m_axi_rresp(m_axi_rresp), .m_axi_rlast(m_axi_rlast), .m_axi_rvalid(m_axi_rvalid), .m_axi_rready(m_axi_rready),
    .outstanding_cnt(mux_outstanding_axi), .axi_err_code(axi_err_code), .axi_err_sub(dbg5_state), .axi_err_addr(dbg6_state), .axi_err_info(dbg7_state[2:0])
  );

  // ================================================================ §82 静态分层（ui 专属实例）
  //   目标：EV/APS/OUT 与 SC/SCAN **从顶层就物理分开**，不再靠运行时信号合成：
  //     · u_mux_axi 恒 USE_NATIVE_PL=0 ⇒ 内部 r_valid_e = m_axi_rvalid（单来源，无歧义）
  //     · u_mux_ui  USE_NATIVE_PL=1   ⇒ 只有 SC/SCAN 一个读源、只有 ui 一个数据来源
  //   由此在结构上消除本 session 反复出现的三类缺陷：
  //     r_valid_e 跨通道合成 / ar_src_q 被多源共享 / IFQ 队首跨通道配错。
  //   SCRATCH_NATIVE=0 时不例化 ui 实例，三目折叠后与改造前**逐拍一致**。

  generate if (SCRATCH_NATIVE) begin : g_ui_chan
    // ui 实例的 AXI 口不参与（纯 ui），接内部 dummy 防悬空（综合后被优化）
    logic [M_AXI_ID_WIDTH-1:0]     d_awid, d_bid, d_arid, d_rid;
    logic [M_AXI_ADDR_WIDTH-1:0]   d_awaddr, d_araddr;
    logic [7:0]                    d_awlen, d_arlen;
    logic [2:0]                    d_awsize, d_arsize;
    logic [1:0]                    d_awburst, d_arburst;
    logic                          d_awvalid, d_wvalid, d_bvalid, d_arvalid, d_rvalid;
    logic                          d_bready, d_rready;      // mux 的 output（不能接常量）
    logic [M_AXI_DATA_WIDTH-1:0]   d_wdata, d_rdata;
    logic [M_AXI_DATA_WIDTH/8-1:0] d_wstrb;
    logic                          d_wlast, d_rlast;
    logic [1:0]                    d_bresp, d_rresp;
    logic [31:0]                   d_os_cnt;
    logic [3:0]                    d_err_code;
    logic [31:0]                   d_err_sub;
    logic [M_AXI_ADDR_WIDTH-1:0]   d_err_addr;              // 与端口同宽
    logic [2:0]                    d_err_info;

    axi_master_mux_multi #(
      .ADDR_W(M_AXI_ADDR_WIDTH), .DATA_W(M_AXI_DATA_WIDTH), .ID_W(M_AXI_ID_WIDTH),
      .USE_NATIVE_PL(1'b1)
    ) u_mux_ui (
      .clk(clk), .reset_n(dp_reset_n),
      // EV / APS / OUT 不接（由 u_mux_axi 承担）
      .ev_rd_req(1'b0), .ev_rd_addr('0), .ev_rd_beats('0),
      .ev_rd_ack(), .ev_rd_data(), .ev_rd_valid(), .ev_rd_last(), .ev_rd_ready(1'b1),
      .aps_rd_req(1'b0), .aps_rd_addr('0), .aps_rd_bytes('0),
      .aps_rd_data(), .aps_rd_valid(), .aps_rd_last(),
      // ★§86（审查问题 5）：CLEAR 在 native 下**必须走 ui**（scratch 在 PL DDR）。
      //   原接法 `.out_wr_req(1'b0)` ⇒ CLEAR 只能由 u_mux_axi（纯 AXI）发出 ⇒
      //   会写到 PS DDR 的 PL 窗口地址（错存储）。现在直接接 scratch_clear 的原始写请求。
      .out_wr_req(clr_wr_req), .out_wr_addr(clr_wr_addr), .out_wr_data('0), .out_wr_strb('0),
      .out_wr_beats(clr_wr_beats), .out_wr_zero(clr_wr_zero),
      .out_wr_gnt(clr_wr_gnt_ui), .out_wr_done(clr_wr_done_ui),
      // SC / SCAN 全接
      .sc_req(acc_rmw_req), .sc_addr(acc_rmw_addr),
      .sc_wdata_lo(eng_rmw_lo), .sc_wdata_hi(eng_rmw_hi), .sc_word_sel(eng_rmw_sel),
      .sc_rdata_lo(sc_rdata_lo_ui), .sc_rdata_hi(sc_rdata_hi_ui),
      .sc_rd_val(sc_rd_val_ui), .sc_done(sc_done_ui), .sc_gnt(sc_gnt_ui),
      .sc_req_tag(sc_owner[1:0]),
      .sc_rd_val_tag(sc_rd_val_tag_ui), .sc_done_tag(sc_done_tag_ui),
      .scan_rd_req(scan_rd_req), .scan_rd_addr(scan_rd_addr), .scan_rd_beats(scan_rd_beats),
      .scan_rd_ack(scan_rd_ack_ui),
      .scan_rd_data(scan_rd_data_ui), .scan_rd_valid(scan_rd_valid_ui),
      .scan_rd_last(scan_rd_last_ui),
      // ui 出口（本实例独占）
      .ui_rd_req(ui_rd_req), .ui_rd_addr(ui_rd_addr), .ui_rd_beats(ui_rd_beats),
      .ui_rd_ack(ui_rd_ack), .ui_rd_data(ui_rd_data), .ui_rd_valid(ui_rd_valid),
      .ui_rd_last(ui_rd_last), .ui_rd_ready(ui_rd_ready),
      .ui_wr_req(ui_wr_req), .ui_wr_addr(ui_wr_addr), .ui_wr_beats(ui_wr_beats),
      .ui_wr_valid(ui_wr_valid), .ui_wr_ack(ui_wr_ack), .ui_wr_data(ui_wr_data),
      .ui_wr_strb(ui_wr_strb), .ui_wr_last(ui_wr_last),
      .ui_wr_ready(ui_wr_ready), .ui_wr_commit(ui_wr_commit),
      // AXI 口：dummy
      .m_axi_awid(d_awid), .m_axi_awaddr(d_awaddr), .m_axi_awlen(d_awlen),
      .m_axi_awsize(d_awsize), .m_axi_awburst(d_awburst), .m_axi_awvalid(d_awvalid),
      .m_axi_awready(1'b0), .m_axi_wdata(d_wdata), .m_axi_wstrb(d_wstrb),
      .m_axi_wlast(d_wlast), .m_axi_wvalid(d_wvalid), .m_axi_wready(1'b0),
      // ★§88：AXI 的 **input** 端口必须接常量 0，不能接未驱动的 dummy wire！
      //   本实例内部 `r_valid_e = ui_rd_valid | m_axi_rvalid`；
      //   若 m_axi_rvalid 悬空为 X ⇒ r_valid_e 恒 X ⇒ scan_rd_valid 传染 X
      //   ⇒ absmax_quant 的 `rb_cnt <= rb_cnt + (rd_valid?1:0) - ...` 变 X
      //   ⇒ 读请求条件 `(RB_D - rb_cnt) >= RB_REQ` 恒假 ⇒ 扫描停在第 64 拍。
      .m_axi_bid('0), .m_axi_bresp(2'b0), .m_axi_bvalid(1'b0), .m_axi_bready(d_bready),
      .m_axi_arid(d_arid), .m_axi_araddr(d_araddr), .m_axi_arlen(d_arlen),
      .m_axi_arsize(d_arsize), .m_axi_arburst(d_arburst), .m_axi_arvalid(d_arvalid),
      .m_axi_arready(1'b0), .m_axi_rid('0), .m_axi_rdata('0),
      .m_axi_rresp(2'b0), .m_axi_rlast(1'b0), .m_axi_rvalid(1'b0), .m_axi_rready(d_rready),
      .outstanding_cnt(ui_os_cnt), .axi_err_code(d_err_code), .axi_err_sub(d_err_sub),
      .axi_err_addr(d_err_addr), .axi_err_info(d_err_info)
    );
  end endgenerate

  // 完成信号按 parameter 静态选源（综合期折叠，不是运行时 mux）
  assign sc_gnt         = SCRATCH_NATIVE ? sc_gnt_ui         : sc_gnt_axi;
  assign sc_done        = SCRATCH_NATIVE ? sc_done_ui        : sc_done_axi;
  assign acc_done       = SCRATCH_NATIVE ? sc_done_ui        : sc_done_axi;
  assign sc_rd_val      = SCRATCH_NATIVE ? sc_rd_val_ui      : sc_rd_val_axi;
  assign acc_rdata_lo   = SCRATCH_NATIVE ? sc_rdata_lo_ui    : sc_rdata_lo_axi;
  assign acc_rdata_hi   = SCRATCH_NATIVE ? sc_rdata_hi_ui    : sc_rdata_hi_axi;
  assign acc_rd_val_tag = SCRATCH_NATIVE ? sc_rd_val_tag_ui  : sc_rd_val_tag_axi;
  assign acc_done_tag   = SCRATCH_NATIVE ? sc_done_tag_ui    : sc_done_tag_axi;
  assign scan_rd_ack    = SCRATCH_NATIVE ? scan_rd_ack_ui    : scan_rd_ack_axi;
  assign scan_rd_data   = SCRATCH_NATIVE ? scan_rd_data_ui   : scan_rd_data_axi;
  assign scan_rd_valid  = SCRATCH_NATIVE ? scan_rd_valid_ui  : scan_rd_valid_axi;
  assign scan_rd_last   = SCRATCH_NATIVE ? scan_rd_last_ui   : scan_rd_last_axi;

  // ---------------------------------------------------------------- 看门狗（WATCHDOG_CYCLES）
  //   从 START 起计数；超阈值 → 拉低 dp_reset_n（数据通路立即回 IDLE）、置 sticky 错误码 9。
  //   写 0 禁用（复位默认）。清零点：新一窗 START / 软复位 / 硬复位。
  logic [31:0] wd_cnt;
  logic        wd_timeout;                 // sticky：超时后保持，直到下一窗 START 或软复位

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n)              wd_cnt <= 32'h0;
    else if (tstate == T_IDLE) wd_cnt <= 32'h0;
    else if (!wd_expired)      wd_cnt <= wd_cnt + 32'd1;
  end

  assign wd_expired = (watchdog_cycles != 32'h0) && (wd_cnt >= watchdog_cycles);

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n)                            wd_timeout <= 1'b0;
    else if (wd_expired)                     wd_timeout <= 1'b1;
    else if (start_pulse | soft_reset_pulse) wd_timeout <= 1'b0;
  end

  // ---------------------------------------------------------------- 状态汇总
  assign st_absmax           = absmax_v;
  assign st_accepted         = accepted;
  assign st_dropped          = dropped;
  assign st_error_code       = cfg_err ? `ERR_CONFIG :
                              (wd_timeout ? `ERR_TIMEOUT :
                              (order_err ? `ERR_ORDER :
                              (bus_ovf ? `ERR_EVT_PROTOCOL :
                              ((acc_sat | quant_clip) ? `ERR_SATURATE : axi_err_code))));
  assign st_completed_window = window_id;
  assign st_event_out_bytes  = `EFHI_EVENT_OUT_BYTES;
  assign st_ldr_out_bytes    = `EFHI_LDR_OUT_BYTES;
  assign st_irq_src          = {(tstate == T_DONE), (st_error_code != 4'd0), wd_timeout};
  // ★irq 用"锁存后"的中断源产生：st_irq_src 是即时状态（tstate==T_DONE 只维持几拍），
  //   直接用它会让 PS 漏中断。改用 r_irq_status（W1C 清除）后，irq 电平保持到软件应答。
  assign irq                 = irq_en & (|irq_status_lat);

  // ---------------- 累加引擎阵列（区带分片）+ 请求汇聚 / 完成回送
  logic [NUM_ENGINES-1:0]    eng_rmw_req;
  logic [NUM_ENGINES-1:0]    eng_rmw_done;      // 读阶段完成（rdata 有效）
  logic [NUM_ENGINES-1:0]    eng_wr_done;       // 写回完成
  logic [NUM_ENGINES-1:0]    eng_rmw_gnt;       // RMW 请求被接受
  logic [NUM_ENGINES-1:0]    eng_sat;
  logic [NUM_ENGINES-1:0]    eng_idle;
  logic [NUM_ENGINES*64-1:0] eng_rmw_addr;
  logic [NUM_ENGINES*32-1:0] eng_acc_cnt;

  logic [3:0]  pend_eng;
  logic        pend_v;

  // 事件按区带 one-hot 分发（同一拍至多一个引擎有效）
  wire [3:0] band_tgt = 4'((ev_y >> `BAND_SHIFT) % {12'b0, num_engines});

  // 事件流背压：目标引擎空闲即可接收；权重为 0 的"空事件"直接消耗
  assign ev_ready = eng_idle[band_tgt] | ~q_lane_valid;

  genvar ge;
  generate
    for (ge = 0; ge < NUM_ENGINES; ge++) begin : g_eng
      wire ev_sel = ev_valid & (band_tgt == 4'(ge)) & q_lane_valid;
      accum_engine #(.ENGINE_ID(ge), .BAND_SHIFT(`BAND_SHIFT)) u_eng (
        .clk(clk), .reset_n(dp_reset_n),
        .ev_valid(ev_sel), .ev_x(ev_x), .ev_y(ev_y), .ev_p(ev_p),
        .ev_bin_l(q_bin_l), .ev_w_l(q_wl), .ev_w_r(q_wr),
        .num_engines(num_engines),
        .scratch_base(scratch_cur),          // ping-pong：本窗所用面
        .out_w(`EFHI_OUT_W), .out_h(`EFHI_OUT_H),
        .rmw_req(eng_rmw_req[ge]),
        .rmw_addr(eng_rmw_addr[ge*64 +: 64]),
        .rmw_wdata_lo(eng_rmw_lo[ge*32 +: 32]),
        .rmw_wdata_hi(eng_rmw_hi[ge*32 +: 32]),
        .rmw_word_sel(eng_rmw_sel[ge*2 +: 2]),
        .rmw_gnt(eng_rmw_gnt[ge]),
        .rmw_rdata_lo(acc_rdata_lo),
        .rmw_rdata_hi(acc_rdata_hi),
        .rmw_done(eng_rmw_done[ge]),
        .rmw_wr_done(eng_wr_done[ge]),
        .acc_counted(eng_acc_cnt[ge*32 +: 32]),
        .sat_flag(eng_sat[ge]),
        .idle(eng_idle[ge])
      );
    end
  endgenerate

  // ---------------------------------------------------------------- RMW 请求仲裁（事务级锁定 + 轮转）
  //   * 事务期间锁定选中引擎 → 写回阶段持续使用其 addr/wdata（多引擎并发下必须稳定）
  //   * 事务间插 1 拍间隙（acc_rmw_req 拉低）→ 让 axi_master_mux 的请求去重（sc_req_seen）复位
  logic        sc_gap;                     // 事务间 1 拍间隙

  wire [NUM_ENGINES-1:0] req_v = eng_rmw_req;
  logic [3:0] pick;
  always_comb begin
    pick = 4'hF;
    for (int k = 0; k < NUM_ENGINES; k++) begin
      int unsigned idx;
      idx = (int'(rr_ptr) + k) % NUM_ENGINES;
      if (req_v[idx] && (pick == 4'hF)) pick = 4'(idx);
    end
  end

  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin
      sc_owner_v <= 1'b0;
      sc_owner   <= 4'h0;
      sc_gap     <= 1'b0;
      rr_ptr     <= 4'h0;
    end else if (acc_done) begin
      sc_owner_v <= 1'b0;                  // 事务完成 → 解锁
      sc_gap     <= 1'b1;                  // 插 1 拍间隙
      rr_ptr     <= 4'(sc_owner + 4'h1);
    end else if (sc_gap) begin
      sc_gap     <= 1'b0;
    end else if (!sc_owner_v && (pick != 4'hF)) begin
      sc_owner_v <= 1'b1;
      sc_owner   <= pick;
    end
  end

  // ★★多笔在飞（第 2 步）：在飞标志改为"有引擎的请求已发出但未写完"。
  //   原 `= sc_owner_v` 只反映"当前正被仲裁的那一笔" ⇒ 多笔在飞时会漏掉已入队的笔，
  //   导致 `eng_rmw_done`（按 tag 分发）对已入队但未被仲裁的引擎不产生完成脉冲。
  // ★注：此处曾想改成 `|eng_sent` 以支持 SC 多笔在飞，但 eng_sent 从未实现（残留引用）。
  //   本轮改用 DataMover 重构 EV/APS/OUT；SC 侧多笔在飞属 WP2 的“评估 SC 侧”，单独立项。
  assign pend_v = sc_owner_v;              // 在飞事务标志（供完成回送 / 阶段收尾）

  // 汇聚输出：事务期间持续输出选中引擎的地址与数据
  always_comb begin
    if (sc_owner_v) begin
      acc_rmw_req  = ~sc_gap;
      acc_rmw_addr = eng_rmw_addr[sc_owner*64 +: 64];
      acc_rmw_lo   = eng_rmw_lo[sc_owner*32 +: 32];
      acc_rmw_hi   = eng_rmw_hi[sc_owner*32 +: 32];
      acc_rmw_sel  = eng_rmw_sel[sc_owner*2 +: 2];
      pend_eng     = sc_owner;
    end else begin
      acc_rmw_req  = 1'b0;
      acc_rmw_addr = 64'h0;
      acc_rmw_lo   = 32'h0;
      acc_rmw_hi   = 32'h0;
      acc_rmw_sel  = 2'h0;
      pend_eng     = 4'h0;
    end
  end

  generate
    for (ge = 0; ge < NUM_ENGINES; ge++) begin : g_done
      assign eng_rmw_done[ge] = pend_v & (acc_rd_val_tag == 2'(ge)) & sc_rd_val;  // 读阶段（A1：按 tag 回送）
      assign eng_wr_done[ge]  = pend_v & (pend_eng == 4'(ge)) & acc_done;   // 写回完成
      // gnt 与 sc_gnt 同拍产生，必须用组合的 pend_eng（pend_v 晚一拍）
      assign eng_rmw_gnt[ge]  = (pend_eng == 4'(ge)) & sc_gnt;              // 请求已被接受
    end
  endgenerate

  assign acc_sat = |eng_sat;

  // ---------------------------------------------------------------- 阶段完成信号（真实驱动）
  //   ⚠ evt_reader.done 是「1 拍脉冲」，必须先锁存成电平再与"引擎空闲"相与：
  //     若脉冲恰落在引擎仍忙的那一拍（真实 DDR 的 B 延迟下必然发生），完成事件会被吞掉，
  //     FSM 将永久停在 T_EVT（延迟注入实测：R=1 / B=31 拍 → timeout 60M 拍仍未完成）。
  logic ev_rd_done_q;
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n)         ev_rd_done_q <= 1'b0;
    else if (start_pulse)    ev_rd_done_q <= 1'b0;      // 本窗启动：重新武装
    else if (ev_reader_done) ev_rd_done_q <= 1'b1;      // 读完成 → 锁存为电平
  end
  //   排水护栏 (mux_outstanding == 0)：配合 +define+SC_DONE_AT_W（SC 完成不等 B）时，
  //   保证"扫描开始前"最后几笔 SC 写已到达从设备；默认路径下该条件天然满足（无副作用）。
  assign ev_done_w  = ev_rd_done_q & (&eng_idle) & ~pend_v & (mux_outstanding == 32'd0);
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) ev_done_r <= 1'b0;
    else             ev_done_r <= ev_done_w;
  // ★ 2026-10-22：ev_done 会因为 mux_outstanding 回落而【二次脉冲】⇒ ABS 被重复启动
  //   ⇒ 第二遍扫描从 scratch_base 再读，其 K_SCAN 拍污染量化遍 ⇒ event 输出后移 512B
  //   （仿真：scan_entries=2、多读 128 拍；板上：位移 64 拍）。窗内只允许启动一次。
  if (!dp_reset_n)            ev_fired_q <= 1'b0;
  else if (tstate == T_DRAIN) ev_fired_q <= 1'b0;
  else if (ev_start_q)        ev_fired_q <= 1'b1;
  end
  assign ev_start_q  = ev_done_w & ~ev_done_r & ~ev_fired_q;   // 窗内一次
  assign ev_done     = ev_start_q;                              // 顶层阶段推进仍用一次脉冲
  //   静默切换护栏：done 是 1 拍脉冲 ⇒ 先锁存；再等"量化写排空"（无挂起请求 + 无在途 OUT 写）
  //   才允许 SCANQUANT→LDR。否则阶段一切换，按阶段仲裁会把量化那笔未授权的写永久饿死 → 死锁
  //   （absmax 在 wr_gnt 就清 wr_pending，最后一笔的 B 可能还没回来）。
  logic quant_done_q, ldr_done_q;
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin
      quant_done_q <= 1'b0;
      ldr_done_q   <= 1'b0;
    end else if (start_pulse) begin
      quant_done_q <= 1'b0;
      ldr_done_q   <= 1'b0;
    end else begin
      if (quant_done_p) quant_done_q <= 1'b1;
      if (ldr_done_p)   ldr_done_q   <= 1'b1;
    end
  end
  //  ★★§160（2026-10-31）：完成条件不能用「共享 owner 队列空」
  //
  //    原条件 `& out_owner_empty` 在 LDR 串行（原设计）时成立，但 WP3 改成
  //    「LDR ∥ DVS」后，`out_owner_q` 是 LDR 与 absmax **共享**的写归属队列，
  //    LDR 会持续写 ldr_out ⇒ owner_cnt 永远有 1~N 个在途 ⇒ out_owner_empty 恒假
  //    ⇒ quant_done 永不成立 ⇒ tstate 死在 T_SCANQUANT
  //    （整板实测：abs.wr_cnt 已到顶 7,500、abs.state 已回 0，但 quant_done=0）。
  //
  //    为什么去掉是安全的：本信号只用于「阶段推进」，**真正的落地保证在
  //    T_DRAIN 的 drain_ok**（= mux_outstanding==0 && 引擎全 idle && 无待发 RMW，
  //    见 L1470）。而 mux_outstanding 已含 wr_fifo_cnt/ifq_cnt，所以切面
  //    （pingpong 翻转）一定在所有写落地之后 —— 不变式 5 不受影响。
  //
  //    `!abs_wr_req` / `!ldr_wr_req` 保留：确保「本来源已不再发新写」。
  assign quant_done = quant_done_q & !abs_wr_req;   // absmax_quant.done（锁存 + 不再发新写）
  assign ldr_done   = ldr_done_q   & !ldr_wr_req;   // LDR 通路完成（锁存 + 不再发新写）

  // 已完成（原 TODO，见 st_error 优先级链 / 看门狗段 / scratch_cur）：
  //   ping-pong 双 scratch（本窗同面，T_LDR 完成翻转）、看门狗超时 → ERROR_CODE=9、
  //   sat_flag / clip 汇总 → ERROR_CODE=2。
  // 待实现：阶段重叠（SCANQUANT(窗 n-1) ∥ EVT(窗 n)、LDR ∥ {EVT, SCANQUANT}）——
  //   需先解耦 LDR 通路并保持"成对就绪"完成语义（两输出张量都写完才置 PAIR_READY）。

  // ---------------------------------------------------------------- 排空完成判据
  //   必须同时满足：AXI 主口无在途事务 + 所有引擎空闲 + 无待完成的 RMW 归属。
  //   只看 mux_outstanding 不够：引擎可能还有一个"已判定、尚未被 mux 接受"的 SC 请求，
  //   若此时切面（ping-pong 翻转），该 SC 会写到下一窗的 scratch 面
  //   （实测现象：A 面被污染 391307/9600000 字节，B 面缺同样多）。
  //
  // ★★§158（2026-10-31）：补 `!quant_busy` —— 原判据漏掉了 absmax_quant 的完成态。
  //   缺口的成因（静态推导）：
  //     `quant_busy` = absmax_quant.busy，覆盖 S_SCAN→S_BROAD→S_RECIP→S_QUANT→S_ZERO
  //     全程，S_DONE 当拍落 0（:426）。
  //     但 drain_ok 只查 mux_outstanding（= rd_st + ifq_cnt + wr_fifo_cnt + W_AW），
  //     而 absmax_quant 内部的输出队列 q_vld / wq_cnt 以及"已判定但 wr_req 尚未发出"
  //     的那一拍，**都还不体现在 mux_outstanding 里** ⇒ 三项同时为 0 ⇒ drain_ok 提前成立。
  //
  //   实际影响面：
  //     · 正常路径 **安全** —— T_DRAIN 只从 T_SCANQUANT 进，而
  //       `quant_done = quant_done_q & !abs_wr_req & out_owner_empty`（:1433）
  //       已经把这两个条件门控掉了
  //     · abort 路径 **有风险** —— `abort_fire = (tstate==T_DRAIN) && drain_ok
  //       && abort_pending`，若 abort 落在 absmax 还有待发写的当拍，
  //       drain_ok 提前为真 ⇒ 切面时该笔写还没落地 ⇒ 污染下一窗（违反不变式 5）
  //
  //   为什么不加 `abs_wr_req`：`busy=1` 时 drain_ok 已为 0，而 busy=0（S_DONE）时
  //   所有写都已在 wr_cnt 里计满且 quant_done 已门控写残留 ⇒ 再加是冗余依赖。
  assign drain_ok = (mux_outstanding == 32'd0) && (&eng_idle) && ~pend_v
                 && !quant_busy;

  // ---------------------------------------------------------------- 调试寄存器 0x0B0
  //   上板定位用（只读）：一次 mrd 就能看出卡在哪个状态，不必上 ILA。
  //   [3:0]  evt_reader.state   [6:4]  mux.rd_st     [7]  ifq_empty
  //   [10:8] tstate             [11]   start_pulse   [15:12] mux.wr_st
  //   [16]   wr_empty           [17]   ev_rd_done_q
  assign dbg_state = {15'b0,
                      ev_rd_done_q,
                      u_axi_mux.wr_empty,
                      u_axi_mux.wr_st,
                      start_pulse,
                      tstate,
                      u_axi_mux.ifq_empty,
                      u_axi_mux.rd_st,
                      u_evt_reader.state};

  // 0x0B4：量化器（absmax_quant）与 scan 相内部状态 —— 用于区分"量化器饿死"与"scan 侧没释放"
  //   [2:0] abs.state  [3] scan_busy  [4] quant_busy  [5] out_owner_empty
  //   [6] scan_rd_req [7] abs_wr_req  [8] abs_wr_gnt  [9] abs.rd_pending
  //   [10] abs.wr_pending  [11] abs.req_hold  [15:12] abs.rd_cnt[3:0]
  //   [19:16] abs.wr_cnt[3:0]  [23:20] abs.rq_out  [27:24] abs.rb_cnt
  assign dbg2_state = {
    2'b0,
    u_absmax_quant.rb_cnt,
    u_absmax_quant.rq_out,
    u_absmax_quant.wr_cnt[3:0],
    u_absmax_quant.rd_cnt[3:0],
    u_absmax_quant.req_hold,
    u_absmax_quant.wr_pending,
    u_absmax_quant.rd_pending,
    abs_wr_gnt,
    abs_wr_req,
    scan_rd_req,
    out_owner_empty,
    quant_busy,
    busy,
    u_absmax_quant.state
  };

  // 0x0B8：量化器实收拍数（正常应等于 total_beats = elem_count/8 = 300000）
  assign dbg3_state = u_absmax_quant.rd_cnt;
  // 0x0BC：[15:0] abs.iss_cnt[15:0]（已发起拍数）  [19:16] mux.ifq_cnt  [24:20] mux.wr_fifo_cnt
  //        [31:25] mux.ifq_tmo_cnt（★WP0 新增：IFQ 强制出队次数，非 0 ⇒ 真机发生过条目滞留）
  assign dbg4_state = {u_axi_mux.ifq_tmo_cnt, u_axi_mux.wr_fifo_cnt, u_axi_mux.ifq_cnt,
                        u_absmax_quant.iss_cnt[15:0]};

  // ================================================================ §188 上板取证
  //   目的：一次上板就能判"少 32 拍"落在 引擎 / mux / 桥 哪一段（替代 ILA）。
  //   计数口径（全部 16 位自由回绕；窗口 start 时清 0）：
  //     0x0F4[15:0] scan_ack_cnt  = mux 受理 scan 读请求的次数（scan_rd_ack 上升）
  //     0x0F4[31:16] ui_last_cnt  = UI 读请求结束次数（ui_rd_valid & ui_rd_last）
  //     0x0F8[15:0] ui_beat_cnt   = UI 返回的 beat 数（ui_rd_valid）
  //     0x0F8[31:16] scan_beat_cnt= 送进 absmax 的 beat 数（scan_rd_valid）
  //
  //   B 档一轮的期望值（elem=1,200,000 ⇒ 300,000 拍/遍；量化 9375 笔 × 32 拍）：
  //     scan_ack_cnt  = 1 + 9375 = 9,376
  //     ui_last_cnt   = 1 + 9375 = 9,376
  //     ui_beat_cnt   = 300,000 + 300,000 = 600,000  → &0xFFFF = 10,176 (0x27C0)
  //     scan_beat_cnt = 600,000                      → &0xFFFF = 10,176 (0x27C0)
  //   判读（卡住时）：
  //     scan_ack_cnt = 9,375 ⇒ mux 没受理 ⇒ 责任在请求方/mux 受理条件（引擎电平）
  //     scan_ack_cnt = 9,376 但 ui_last_cnt = 9,375 ⇒ 桥/主控吞了一笔
  //     ui_beat_cnt = 10,144 (少 32) ⇒ 数据没从 MIG 回来
  //     ui_beat_cnt = 10,176 但 scan_beat_cnt = 10,144 ⇒ mux 出口丢（路由/ready）
  logic [15:0] dbg_scan_ack_cnt, dbg_ui_last_cnt, dbg_ui_beat_cnt, dbg_scan_beat_cnt;
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      dbg_scan_ack_cnt  <= 16'd0;
      dbg_ui_last_cnt   <= 16'd0;
      dbg_ui_beat_cnt   <= 16'd0;
      dbg_scan_beat_cnt <= 16'd0;
    end else if (start_pulse) begin
      dbg_scan_ack_cnt  <= 16'd0;
      dbg_ui_last_cnt   <= 16'd0;
      dbg_ui_beat_cnt   <= 16'd0;
      dbg_scan_beat_cnt <= 16'd0;
    end else begin
      if (scan_rd_ack)  dbg_scan_ack_cnt  <= dbg_scan_ack_cnt  + 16'd1;
      if (scan_rd_valid) dbg_scan_beat_cnt <= dbg_scan_beat_cnt + 16'd1;
      if (ui_rd_valid) begin
        dbg_ui_beat_cnt <= dbg_ui_beat_cnt + 16'd1;
        if (ui_rd_last) dbg_ui_last_cnt <= dbg_ui_last_cnt + 16'd1;
      end
    end
  end
  assign dbg9_state  = {dbg_ui_last_cnt,   dbg_scan_ack_cnt};
  assign dbg10_state = {dbg_scan_beat_cnt, dbg_ui_beat_cnt};
  // ================================================================ WP5：PL DDR4 native 通路
  //   语义：1 条命令 = 1 个 UI 字（32 B）；前端 32 B 拍与 UI 字 1:1
  //   注：本步只接管线（USE_NATIVE_PL 仍为 0），行为与基线逐拍一致。


  // ★100MHz(mux 侧) <-> ui_clk(300MHz, MIG 侧) 异步桥：内含 4 条 gray 码双时钟 FIFO
  //   native UI 的 app_* 同步于 ui_clk；100MHz 的 1 拍 app_en 会被 300MHz 采到 3 次 => 必须跨域
  ui_async_bridge #(
    .ADDR_W (M_AXI_ADDR_WIDTH),
    .DATA_W (M_AXI_DATA_WIDTH),
    .UI_AW  (29)
  ) u_ui_mig (
    .clk(clk), .reset_n(dp_reset_n),
    .clk_ui(clk_ui), .reset_ui_n(dp_reset_n),
    .rd_req(ui_rd_req), .rd_addr(ui_rd_addr), .rd_beats(ui_rd_beats),
    .rd_ack(ui_rd_ack), .rd_valid(ui_rd_valid), .rd_data(ui_rd_data),
    .rd_last(ui_rd_last), .rd_ready(ui_rd_ready),
    .wr_req(ui_wr_req), .wr_addr(ui_wr_addr), .wr_beats(ui_wr_beats),
    .wr_ack(ui_wr_ack), .wr_valid(ui_wr_valid), .wr_data(ui_wr_data),
    .wr_strb(ui_wr_strb), .wr_last(ui_wr_last), .wr_ready(ui_wr_ready),
    .wr_commit(ui_wr_commit),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid),
    .init_calib_complete(ddr_ready)
  );

endmodule