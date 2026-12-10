// ============================================================================
// ctrl_regs_axi_lite —— AXI4-Lite 从口 + 寄存器文件
//   寄存器映射见 efhi_preprocess_defs.svh / docs/接口与寄存器定义.md
//   风格：扁平端口、clk + 低有效 reset_n
// ============================================================================
`include "efhi_preprocess_defs.svh"

module ctrl_regs_axi_lite #(
  parameter int C_S_AXI_ADDR_WIDTH = 12
)(
  input  logic                          clk,
  input  logic                          reset_n,

  // ---------------- AXI4-Lite slave ----------------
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

  // ---------------- 配置输出（数据通路） ----------------
  output logic        start_pulse,
  output logic        abort_pulse,
  output logic        irq_en,
  output logic [2:0]  irq_status,      // ★锁存的中断源（W1C 清除），供顶层产生稳定 irq 电平
  output logic [31:0] window_id,
  output logic [63:0] window_end,
  output logic [31:0] window_us,
  output logic [7:0]  flags,
  output logic [63:0] evt_addr,
  output logic [31:0] rec_count,
  // （v2 删除 SKEW_US：上板时间戳严格有序，寄存器长期未实现 ✗）
  output logic [63:0] event_out_addr,
  output logic [63:0] ldr_out_addr,
  output logic [63:0] scratch_a_addr,
  output logic [63:0] scratch_b_addr,
  output logic [63:0] aps_addr,
  output logic [31:0] aps_stride,
  output logic [15:0] roi_x0,
  output logic [15:0] roi_y0,
  output logic [3:0]  num_engines,
  output logic [31:0] watchdog_cycles,
  output logic        cfg_err,             // WINDOW_US 写非法值时置位（sticky；写回合法值 / 软复位清除）
  output logic        soft_reset_pulse,    // CTRL.bit3 自清写 → 1 拍脉冲（数据通路软复位，配置保留）

  // ---------------- 状态回读（数据通路） ----------------
  input  logic [31:0] st_absmax,
  input  logic [31:0] st_accepted,
  input  logic [31:0] st_dropped,
  input  logic [31:0] st_drop_roi,
  input  logic [3:0]  st_error_code,
  input  logic [31:0] st_status,
  // ---- 热点像素剔除（方案 A，默认关闭）----
  output logic        o_hot_en,
  output logic [31:0] o_hot0, o_hot1, o_hot2, o_hot3,
  output logic [63:0] o_exp_end,
  output logic [31:0] o_frame_span,
  input  logic [31:0] i_hot_drop,
  input  logic [31:0] i_dbg_r0,        // ★调试：第 0 行收到 rd_last 时的拍数
  input  logic [31:0] i_dbg_r1,        // ★调试：第 1 行拍数
  input  logic [31:0] i_dbg_r1a,       // ★调试：第 1 行起始地址
  input  logic [31:0] i_dbg_col_a,     // ★调试：row0/col0 的 rz_b0/o0/ra_e/ra_o
  input  logic [31:0] i_dbg_col_b,     // ★调试：row0/col0 的窗口低 4 字节
  input  logic [31:0] i_dbg_sum,       // ★调试：row0/col0 的 rz_s[2],rz_s[0]
  input  logic [31:0] dbg_state,           // 0x0B0 只读调试寄存器（内部状态汇总，上板定位用）
  input  logic [31:0] dbg2_state,          // 0x0B4 只读调试寄存器 #2（量化器/scan 相）
  input  logic [31:0] dbg3_state,          // 0x0B8 只读调试寄存器 #3（量化器实收拍数）
  input  logic [31:0] dbg4_state,          // 0x0BC 只读调试寄存器 #4（已发拍数 / 在途占用）
  input  logic [31:0] dbg5_state,          // 0x0C0 AXI 错误子码
  input  logic [63:0] dbg6_state,          // 0x0C4/0x0C8 首错地址(低/高)
  input  logic [31:0] dbg7_state,          // 0x0CC 首错方向
  // ---- §168 上板定位：事件窗口与首条记录（只读）----
  input  logic [63:0] dbg8_t0,             // 0x0D0/0x0D4 窗口下界 t0q
  input  logic [63:0] dbg8_t1,             // 0x0D8/0x0DC 窗口上界 t1q
  input  logic [31:0] dbg8_first_t,        // 0x0E0 首条记录时间戳
  input  logic [31:0] dbg8_first_xy,       // 0x0E8 首条记录 {y[15:0],x[15:0]}
  input  logic [7:0]  dbg8_flags,          // 0x0F0 {seen,order_err,hot_hit,accept,in_roi,in_win,beat_buf_v,rsvd}
  // ---- §188 上板取证（只读；定位"少 32 拍"落在哪一段，出正式 bit 可删）----
  input  logic [31:0] dbg9_state,          // 0x0F4 {scan 受理次数[15:0], UI 请求完成次数[15:0]}
  input  logic [31:0] dbg10_state,         // 0x0F8 {UI 返回 beat 数[15:0], 送 absmax 的 beat 数[15:0]}
  input  logic [31:0] st_completed_window,
  input  logic [31:0] st_event_out_bytes,
  input  logic [31:0] st_ldr_out_bytes,
  input  logic [2:0]  st_irq_src,          // {PAIR_READY, ERROR, WATCHDOG}
  // ---- WP1 scratch clear (IP-side zeroing, replaces 72ms PS memset) ----
  output logic        o_clear_en,          // bit0: auto clear current face at window start
  output logic [31:0] o_clear_len,         // bytes to clear (0 = default)
  input  logic [63:0] i_clear_addr,        // readback: clear base address
  input  logic [31:0] i_clear_cycles       // readback: clear duration in cycles
);
  // ---------------------------------------------------------------- 寄存器
  logic [31:0] r_ctrl;
  logic [31:0] r_irq_status;

  // ---------------------------------------------------------------- 写通道
  logic                    wr_hs;          // AW + W 同时有效
  logic [31:0]             wr_data;
  logic [C_S_AXI_ADDR_WIDTH-1:0] wr_addr;

  assign s_axi_awready = wr_hs;
  assign s_axi_wready  = wr_hs;
  assign wr_hs         = s_axi_awvalid & s_axi_wvalid & ~s_axi_bvalid;
  assign wr_addr       = s_axi_awaddr;
  assign wr_data       = s_axi_wdata;
  assign s_axi_bresp   = 2'b00;

  // WINDOW_US 合法性：
  //   原实现只允许 5000 / 10000 µs。§169（2026-11-02）按需求放宽为
  //   **任意 1 … 100000 µs**，以便用小数据集调试（例如数据只覆盖 0.5 ms 时用 1000）。
  //   约束：调用方需保证 WINDOW_US < WINDOW_END（否则 t0 = t_end − T 会下溢）。
  logic win_us_illegal, win_us_legal;
  logic win_us_ok;
  assign win_us_ok      = (wr_data != 32'd0) && (wr_data <= 32'd100_000);
  assign win_us_illegal = wr_hs && (wr_addr == `REG_WINDOW_US) && !win_us_ok;
  assign win_us_legal   = wr_hs && (wr_addr == `REG_WINDOW_US) &&  win_us_ok;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      s_axi_bvalid <= 1'b0;
    end else begin
      if (wr_hs)      s_axi_bvalid <= 1'b1;
      else if (s_axi_bready) s_axi_bvalid <= 1'b0;
    end
  end

  // ---------------------------------------------------------------- 寄存器写入
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      r_ctrl             <= 32'h0;
      r_irq_status       <= 32'h0;
      window_id          <= 32'h0;
      window_end       <= 64'h0;
      window_us          <= `EFHI_T_US;        // 复位默认 T = 10 ms（可写 5000/10000）
      cfg_err            <= 1'b0;
      flags              <= 8'h0;
      evt_addr           <= 64'h0;
      rec_count          <= 32'h0;

      event_out_addr     <= 64'h0;
      ldr_out_addr       <= 64'h0;
      scratch_a_addr     <= 64'h0;
      scratch_b_addr     <= 64'h0;
      aps_addr           <= 64'h0;
      aps_stride         <= 32'd3840;          // 1280*3
      roi_x0             <= `EFHI_ROI_X0;
      roi_y0             <= `EFHI_ROI_Y0;
      num_engines        <= `MAX_ENGINES;
      watchdog_cycles    <= 32'd0;
      o_hot_en <= 1'b0;                       // 默认关闭 ⇒ 功能与改前逐位相同
      o_exp_end <= 64'h0;
      o_frame_span <= 32'h0;
      o_hot0 <= 32'hFFFF_FFFF; o_hot1 <= 32'hFFFF_FFFF;
      o_hot2 <= 32'hFFFF_FFFF; o_hot3 <= 32'hFFFF_FFFF;
      start_pulse        <= 1'b0;
      abort_pulse        <= 1'b0;
      soft_reset_pulse   <= 1'b0;
      o_clear_en         <= 1'b0;                       // ★WP1：默认关闭（功能与改前逐位相同）
      o_clear_len        <= 32'd0;                      // 0 = 用默认 EFHI_SCRATCH_BYTES
    end else begin
      start_pulse <= 1'b0;
      abort_pulse <= 1'b0;
      soft_reset_pulse <= 1'b0;

      // IRQ 状态 W1C
      if (st_irq_src[0]) r_irq_status[0] <= 1'b1;
      if (st_irq_src[1]) r_irq_status[1] <= 1'b1;
      if (st_irq_src[2]) r_irq_status[2] <= 1'b1;

      // 配置错误 sticky：写非法 WINDOW_US 置位；写回合法值或 SOFT_RESET 清除
      if (soft_reset_pulse)    cfg_err <= 1'b0;
      else if (win_us_illegal) cfg_err <= 1'b1;
      else if (win_us_legal)   cfg_err <= 1'b0;

      if (wr_hs) begin
        case (wr_addr)
          `REG_CTRL: begin
            r_ctrl            <= wr_data & ~32'h8;   // bit3 SOFT_RESET 自清（回读恒 0）
            start_pulse       <= wr_data[0];
            abort_pulse       <= wr_data[1];
            soft_reset_pulse  <= wr_data[3];
          end
          `REG_IRQ_STATUS: r_irq_status <= r_irq_status & ~wr_data;   // W1C
          `REG_WINDOW_ID:  window_id    <= wr_data;
          `REG_WINDOW_END_LO: window_end[31:0]  <= wr_data;
          `REG_WINDOW_END_HI: window_end[63:32] <= wr_data;
          `REG_WINDOW_US:  if (win_us_legal) window_us <= wr_data;    // 非法值拒绝写入（保持原值）并置 cfg_err
          `REG_FLAGS:      flags        <= wr_data[7:0];              // bit6 WIN_CENTER 默认 0（窗口以 center 为中心）
          `REG_EVT_ADDR_LO: evt_addr[31:0]  <= wr_data;
          `REG_EVT_ADDR_HI: evt_addr[63:32] <= wr_data;
          `REG_REC_COUNT:  rec_count    <= wr_data;
          // （v2：0x84 空置 —— 原 SKEW_US 已删除；写此地址被忽略 ✓）
          `REG_EVENT_OUT_ADDR_LO: event_out_addr[31:0]  <= wr_data;
          `REG_EVENT_OUT_ADDR_HI: event_out_addr[63:32] <= wr_data;
          `REG_LDR_OUT_ADDR_LO:   ldr_out_addr[31:0]    <= wr_data;
          `REG_LDR_OUT_ADDR_HI:   ldr_out_addr[63:32]   <= wr_data;
          `REG_SCRATCH_A_LO: scratch_a_addr[31:0]  <= wr_data;
          `REG_SCRATCH_A_HI: scratch_a_addr[63:32] <= wr_data;
          `REG_SCRATCH_B_LO: scratch_b_addr[31:0]  <= wr_data;
          `REG_SCRATCH_B_HI: scratch_b_addr[63:32] <= wr_data;
          `REG_APS_ADDR_LO:  aps_addr[31:0]        <= wr_data;
          `REG_APS_ADDR_HI:  aps_addr[63:32]       <= wr_data;
          `REG_APS_STRIDE:   aps_stride            <= wr_data;
          `REG_ROI_XY: begin
            roi_x0 <= wr_data[15:0];
            roi_y0 <= wr_data[31:16];
          end
          `REG_NUM_ENGINES: num_engines   <= wr_data[3:0];
          `REG_WATCHDOG_CYCLES: watchdog_cycles <= wr_data;
          `REG_EXP_END_LO:  o_exp_end[31:0]  <= wr_data;
          `REG_EXP_END_HI:  o_exp_end[63:32] <= wr_data;
          `REG_FRAME_SPAN:  o_frame_span     <= wr_data;
          `REG_HOT_EN: o_hot_en <= wr_data[0];
          // ---- WP1：清零控制 ----
          `REG_CLEAR_CTRL: o_clear_en  <= wr_data[0];     // bit0 EN（窗口开始自动清本窗面）
          `REG_CLEAR_LEN:  o_clear_len <= wr_data;        // 0 = 用默认
          `REG_HOT0:   o_hot0   <= wr_data;
          `REG_HOT1:   o_hot1   <= wr_data;
          `REG_HOT2:   o_hot2   <= wr_data;
          `REG_HOT3:   o_hot3   <= wr_data;
          default: ;                                                // 保留地址：忽略
        endcase
      end
    end
  end

  assign irq_en = r_ctrl[2];

  // ★中断源引到顶层：r_irq_status 是 W1C 锁存款，用它产生 irq 电平才不会漏
  //   （原来顶层用 |st_irq_src，T_DONE 一过就落下，PS 可能来不及响应）
  assign irq_status = r_irq_status[2:0];

  // ---------------------------------------------------------------- 读通道
  logic [C_S_AXI_ADDR_WIDTH-1:0] rd_addr_q;
  logic                          rd_pending;

  assign s_axi_arready = ~rd_pending & ~s_axi_rvalid;
  assign s_axi_rresp   = 2'b00;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rd_pending <= 1'b0;
      rd_addr_q  <= '0;
      s_axi_rvalid <= 1'b0;
      s_axi_rdata  <= 32'h0;
    end else begin
      if (s_axi_arvalid && s_axi_arready) begin
        rd_addr_q  <= s_axi_araddr;
        rd_pending <= 1'b1;
      end

      if (rd_pending && !s_axi_rvalid) begin
        s_axi_rvalid <= 1'b1;
        rd_pending   <= 1'b0;
        case (rd_addr_q)
          `REG_ID:                 s_axi_rdata <= `EFHI_ABI;
          `REG_VERSION:            s_axi_rdata <= `EFHI_VERSION;
          `REG_CTRL:               s_axi_rdata <= r_ctrl;
          `REG_WINDOW_ID:          s_axi_rdata <= window_id;
          `REG_WINDOW_END_LO:    s_axi_rdata <= window_end[31:0];
          `REG_WINDOW_END_HI:    s_axi_rdata <= window_end[63:32];
          `REG_WINDOW_US:          s_axi_rdata <= window_us;
          `REG_FLAGS:              s_axi_rdata <= {24'h0, flags};
          `REG_ABSMAX:             s_axi_rdata <= st_absmax;
          `REG_ACCEPTED:           s_axi_rdata <= st_accepted;
          `REG_DROPPED:            s_axi_rdata <= st_dropped;
          `REG_DROP_ROI:           s_axi_rdata <= st_drop_roi;
          `REG_ERROR_CODE:         s_axi_rdata <= {28'h0, st_error_code};
          `REG_STATUS:             s_axi_rdata <= st_status;
          `REG_IRQ_STATUS:         s_axi_rdata <= r_irq_status;
          12'h0B0:                 s_axi_rdata <= dbg_state;   // 调试：内部状态（只读）
        12'h0B4:                 s_axi_rdata <= dbg2_state;  // 调试 #2：量化器/scan 相（只读）
        12'h0B8:                 s_axi_rdata <= dbg3_state;  // 调试 #3：abs.rd_cnt（实收拍数）
        12'h0BC:                 s_axi_rdata <= dbg4_state;  // 调试 #4：abs.iss_cnt / ifq / wr_fifo
        // ---- WP1：清零只读回显 ----
        `REG_CLEAR_CTRL:         s_axi_rdata <= {31'h0, o_clear_en};   // 自读（诊断用）
        `REG_CLEAR_ADDR_LO:      s_axi_rdata <= i_clear_addr[31:0];
        `REG_CLEAR_ADDR_HI:      s_axi_rdata <= i_clear_addr[63:32];
        `REG_CLEAR_CYCLES:       s_axi_rdata <= i_clear_cycles;
        12'h0C0:                 s_axi_rdata <= dbg5_state;  // 调试 #5：孤儿B/BRESP/RRESP 计数
        12'h0C4:                 s_axi_rdata <= dbg6_state[31:0];   // 首错地址低 32 位
        12'h0C8:                 s_axi_rdata <= dbg6_state[63:32];  // 首错地址高 32 位
        12'h0CC:                 s_axi_rdata <= dbg7_state;        // 首错方向
        // ---- §168：窗口/首条记录（0x200 段；0x200/0x210/0x220/0x230 均 16 B 对齐）----
        //   ★不能用 0x0D0~0x0E4：那是 HOT_EN / HOT0..3 / HOT_DROP 的既有地址。
        `REG_DBG_T0_LO:          s_axi_rdata <= dbg8_t0[31:0];
        `REG_DBG_T0_HI:          s_axi_rdata <= dbg8_t0[63:32];
        `REG_DBG_T1_LO:          s_axi_rdata <= dbg8_t1[31:0];
        `REG_DBG_T1_HI:          s_axi_rdata <= dbg8_t1[63:32];
        `REG_DBG_FIRST_T:        s_axi_rdata <= dbg8_first_t;
        `REG_DBG_FIRST_XY:       s_axi_rdata <= dbg8_first_xy;
        `REG_DBG_EVT_FLAGS:      s_axi_rdata <= {24'h0, dbg8_flags};
        12'h0E4:                 s_axi_rdata <= i_hot_drop;        // 热点剔除计数
                12'h240:                 s_axi_rdata <= i_dbg_r0;
                12'h244:                 s_axi_rdata <= i_dbg_r1;
                12'h248:                 s_axi_rdata <= i_dbg_r1a;
                12'h24C:                 s_axi_rdata <= i_dbg_col_a;
                12'h250:                 s_axi_rdata <= i_dbg_col_b;
                12'h254:                 s_axi_rdata <= i_dbg_sum;
        // ---- §188 上板取证（0x0F4/0x0F8；原为"Axi 错误分类"预留段）----
        12'h0F4:                 s_axi_rdata <= dbg9_state;
        12'h0F8:                 s_axi_rdata <= dbg10_state;
          `REG_COMPLETED_WINDOW:   s_axi_rdata <= st_completed_window;
          `REG_EVENT_OUT_BYTES:    s_axi_rdata <= st_event_out_bytes;
          `REG_LDR_OUT_BYTES:      s_axi_rdata <= st_ldr_out_bytes;
          `REG_EVT_ADDR_LO:        s_axi_rdata <= evt_addr[31:0];
          `REG_EVT_ADDR_HI:        s_axi_rdata <= evt_addr[63:32];
          `REG_REC_COUNT:          s_axi_rdata <= rec_count;
          // （v2：0x84 空置 ✓）
          `REG_EVENT_OUT_ADDR_LO:  s_axi_rdata <= event_out_addr[31:0];
          `REG_EVENT_OUT_ADDR_HI:  s_axi_rdata <= event_out_addr[63:32];
          `REG_LDR_OUT_ADDR_LO:    s_axi_rdata <= ldr_out_addr[31:0];
          `REG_LDR_OUT_ADDR_HI:    s_axi_rdata <= ldr_out_addr[63:32];
          `REG_SCRATCH_A_LO:       s_axi_rdata <= scratch_a_addr[31:0];
          `REG_SCRATCH_A_HI:       s_axi_rdata <= scratch_a_addr[63:32];
          `REG_SCRATCH_B_LO:       s_axi_rdata <= scratch_b_addr[31:0];
          `REG_SCRATCH_B_HI:       s_axi_rdata <= scratch_b_addr[63:32];
          `REG_APS_ADDR_LO:        s_axi_rdata <= aps_addr[31:0];
          `REG_APS_ADDR_HI:        s_axi_rdata <= aps_addr[63:32];
          `REG_APS_STRIDE:         s_axi_rdata <= aps_stride;
          `REG_ROI_XY:             s_axi_rdata <= {roi_y0, roi_x0};
          `REG_NUM_ENGINES:        s_axi_rdata <= {28'h0, num_engines};
          `REG_WATCHDOG_CYCLES:    s_axi_rdata <= watchdog_cycles;
          default:                 s_axi_rdata <= 32'hDEAD_BEEF;
        endcase
      end else if (s_axi_rvalid && s_axi_rready) begin
        s_axi_rvalid <= 1'b0;
      end
    end
  end

  // 注：geometry 寄存器已删除（几何固定 1280×720 → 800×600）；0x058~0x064 为空置区；
  //     未映射地址读值 0xDEAD_BEEF，便于发现地址译码错误。
  // TODO(spec): SOFT_RESET（CTRL[3]）需驱动数据通路复位；ABORT 需中止当前窗并置 ERROR_CODE。
endmodule

