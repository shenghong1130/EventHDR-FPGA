// ============================================================================
// axi_master_mux —— 多通道仲裁 + AXI4 主口（串行单未完成版，M1 功能基线）
//
//   通道与优先级：SC（scratch RMW）> EVT（事件读）> SCAN（扫描读）> APS > OUT（输出写）
//
//   读：一个逻辑请求按 4KB 边界自动分段（多次 AR），数据流式转发，
//       请求方看到的是"整批 last"（最后一段的最后一个 beat）
//   写：AW → W → B 单 beat 事务（输出张量由上层按 beat 逐次请求）
//   RMW：AR(16B) → 回 rdata + sc_rd_val(1拍，引擎据此算新值) →
//        下一拍用更新后的 sc_wdata_* 写回 → B → sc_done
//
//   注：多未完成事务队列（吞吐优化）与 ID 路由为后续版本；
//       本版优先保证协议与数值正确（串行、单未完成），语义与多未完成版一致。
// ============================================================================
`include "efhi_preprocess_defs.svh"

module axi_master_mux #(
  parameter int ADDR_W = 64,
  parameter int DATA_W = 256,
  parameter int ID_W   = 4
)(
  input  logic clk,
  input  logic reset_n,

  // ---------------- 事件读（来自 evt_reader）
  input  logic              ev_rd_req,
  input  logic [ADDR_W-1:0] ev_rd_addr,
  input  logic [31:0]       ev_rd_beats,
  output logic [DATA_W-1:0] ev_rd_data,
  output logic              ev_rd_valid,
  output logic              ev_rd_last,
  input  logic              ev_rd_ready,      // 事件通道背压（来自 evt_reader）

  // ---------------- scratch 读改写（多引擎汇聚）
  input  logic              sc_req,
  input  logic [ADDR_W-1:0] sc_addr,
  input  logic [31:0]       sc_wdata_lo,
  input  logic [31:0]       sc_wdata_hi,
  input  logic [1:0]        sc_word_sel,      // 0:仅 lo, 1:仅 hi, 2:两者
  output logic [31:0]       sc_rdata_lo,
  output logic [31:0]       sc_rdata_hi,
  output logic              sc_rd_val,        // 读数据有效（1 拍；引擎在下拍更新 wdata）
  output logic              sc_done,          // 整个 RMW 完成（写回已提交）
  output logic              sc_gnt,           // RMW 请求被接受（1 拍；引擎据此撤下 req）

  // ---------------- 扫描读（absmax_quant 两遍扫描）
  input  logic              scan_rd_req,
  output logic scan_rd_ack,   // 保持旧行为：恒 0（不使用）
  input  logic [ADDR_W-1:0] scan_rd_addr,
  input  logic [31:0]       scan_rd_beats,
  output logic [DATA_W-1:0] scan_rd_data,
  output logic              scan_rd_valid,
  output logic              scan_rd_last,

  // ---------------- APS 行读（来自 ldr_path）
  input  logic              aps_rd_req,
  input  logic [ADDR_W-1:0] aps_rd_addr,
  input  logic [15:0]       aps_rd_bytes,
  output logic [DATA_W-1:0] aps_rd_data,
  output logic              aps_rd_valid,
  output logic              aps_rd_last,

  // ---------------- 输出写（量化结果 / LDR）
  input  logic              out_wr_req,
  input  logic [ADDR_W-1:0] out_wr_addr,
  input  logic [DATA_W-1:0] out_wr_data,
  input  logic [DATA_W/8-1:0] out_wr_strb,
  output logic              out_wr_gnt,
  output logic              out_wr_done,

  // ---------------- AXI4 主口
  output logic [ID_W-1:0]         m_axi_awid,
  output logic [ADDR_W-1:0]       m_axi_awaddr,
  output logic [7:0]              m_axi_awlen,
  output logic [2:0]              m_axi_awsize,
  output logic [1:0]              m_axi_awburst,
  output logic                    m_axi_awvalid,
  input  logic                    m_axi_awready,
  output logic [DATA_W-1:0]       m_axi_wdata,
  output logic [DATA_W/8-1:0]     m_axi_wstrb,
  output logic                    m_axi_wlast,
  output logic                    m_axi_wvalid,
  input  logic                    m_axi_wready,
  input  logic [ID_W-1:0]         m_axi_bid,
  input  logic [1:0]              m_axi_bresp,
  input  logic                    m_axi_bvalid,
  output logic                    m_axi_bready,
  output logic [ID_W-1:0]         m_axi_arid,
  output logic [ADDR_W-1:0]       m_axi_araddr,
  output logic [7:0]              m_axi_arlen,
  output logic [2:0]              m_axi_arsize,
  output logic [1:0]              m_axi_arburst,
  output logic                    m_axi_arvalid,
  input  logic                    m_axi_arready,
  input  logic [ID_W-1:0]         m_axi_rid,
  input  logic [DATA_W-1:0]       m_axi_rdata,
  input  logic [1:0]              m_axi_rresp,
  input  logic                    m_axi_rlast,
  input  logic                    m_axi_rvalid,
  output logic                    m_axi_rready,

  // ---------------- 状态
  output logic [31:0] outstanding_cnt,
  output logic [3:0]  axi_err_code        // 1 = AXI 错误
);
  localparam int BEAT_BYTES = DATA_W/8;

  localparam logic [2:0] K_EV = 3'd0, K_SCAN = 3'd1, K_APS = 3'd2, K_SC = 3'd3;

  typedef enum logic [2:0] {
    S_IDLE, S_RD_AR, S_RD_DATA, S_SC_AR, S_SC_DATA, S_WR_AW, S_WR_W, S_WR_RESP
  } st_e;
  st_e st;

  // ---------------------------------------------------------------- 4KB 不跨的突发长度
  function automatic logic [7:0] seg_len_4kb(input logic [63:0] addr, input logic [31:0] want);
    logic [13:0] bytes_to_4kb;
    logic [15:0] max_beats, n;
    begin
      bytes_to_4kb = 14'h1000 - addr[11:0];
      max_beats    = bytes_to_4kb / 16'(BEAT_BYTES);
      if (max_beats == 0) max_beats = 16'd1;                 // 地址恰在 4KB 界尾
      n = (want > 32'(max_beats)) ? max_beats : want[15:0];
      seg_len_4kb = 8'(n - 16'd1);
    end
  endfunction

  // ---------------------------------------------------------------- 事务寄存器
  logic [63:0] rd_addr_q;
  logic [31:0] rd_rem_q;                 // 剩余 beat（本请求）
  logic [2:0]  rd_kind_q;
  logic        rd_active;                // 读请求未完成（跨段；段间可插入 SC/写）
  logic        sc_req_seen;              // SC 请求已接受（防止电平型 req 被重复发起）
  logic        out_req_seen;             // 输出写请求已接受

  wire rd_ready_ok = (rd_kind_q == K_EV) ? ev_rd_ready : 1'b1;   // 消费者是否可接收

  // 段长策略（m_axi_arlen = beats-1；4KB 不跨由 seg_len_4kb 保证）：
  //   SC ：1 beat —— RMW 原子性（读 1 beat → 引擎算 → 写回）
  //   EV ：1 beat —— 必须"段间可插 SC"，否则事件阶段死锁（单未完成 mux 的固有限制：
  //        段内被事件背压卡住时无法回 IDLE 授 SC → 引擎不空闲 → 事件不发 → rready=0）。
  //        事件阶段吞吐改善依赖后续"读方向多未完成"改造；EV 段长不可在此放大。
  //   SCAN/APS：取到 4KB 界 —— 长 burst，吞吐优先（无 SC 竞争）
  logic [7:0] seg_len;
  always_comb begin
    logic [31:0] want;
    case (rd_kind_q)
      K_SC, K_EV: want = 32'd1;
      default:    want = rd_rem_q;
    endcase
    seg_len = seg_len_4kb(rd_addr_q, want);
  end
  logic [63:0] sc_addr_q;
  logic [63:0] sc_rd_addr_q;
  logic [1:0]  sc_sel_q;
  logic        sc_beat;                  // SC 读写 beat 阶段：0 = lo，1 = hi
  // SC 窄传输（4B）的字节通道对齐（AXI4 A3.4.3）：数据/WSTRB 必须落在地址对应的通道上。
  //   256-bit 总线 → 5 位字节偏移；hi 通道 = lo + 4（5 位自然回绕）
  logic [4:0]  sc_lane_q;                // lo 起始字节通道（接受请求时锁存）
  // hi 通道由 "lo 地址 + 4" 决定：跨 4KB 边界时地址进位使通道回绕到 0，
  // 与我们把 lo/hi 拆为两次独立单 beat 事务后的第二个事务地址严格一致。
  wire  [63:0] sc_addr_p4  = sc_addr_q + 64'd4;      // 第二次事务地址（lo + 4）
  wire  [4:0]  sc_lane_hi = sc_addr_p4[4:0];         // 通道随地址进位自然回绕
  wire  [8:0]  sc_off_lo  = {sc_lane_q,  3'b000};    // lane × 8
  wire  [8:0]  sc_off_hi  = {sc_lane_hi, 3'b000};
  logic        wr_is_sc;                 // 当前写事务是否属于 RMW 写回
  logic [63:0] wr_addr_q;
  logic [2:0]  wr_size_q;
  logic [DATA_W-1:0]   wr_data_q;        // OUT 写的数据（锁存）
  logic [DATA_W/8-1:0] wr_strb_q;

  assign m_axi_awid    = '0;
  assign m_axi_arid    = '0;
  assign m_axi_awburst = 2'b01;          // INCR
  assign m_axi_arburst = 2'b01;
  assign m_axi_bready  = 1'b1;
  // rready 由消费者背压控制：EV 通道用 evt_reader 的 rd_ready，其余通道恒接收
  assign m_axi_rready  = (st == S_SC_DATA) ||
                         ((st == S_RD_DATA) && ((rd_kind_q == K_EV) ? ev_rd_ready : 1'b1));

  // 写数据组装：SC 用引擎更新后的 sc_wdata_*（下拍采样），OUT 用锁存值
  logic [DATA_W-1:0]   wr_data_comb;
  logic [DATA_W/8-1:0] wr_strb_comb;
  always_comb begin
    wr_data_comb = wr_data_q;
    wr_strb_comb = wr_strb_q;
    if (wr_is_sc) begin
      // 4 字节粒度：beat0 写 lo（sel≠1），beat1 写 hi（sel≠0）
      // 数据与 WSTRB 均按地址字节通道对齐（AXI4 A3.4.3 窄传输规则）
      wr_data_comb = {DATA_W{1'b0}};
      wr_strb_comb = '0;
      if (!sc_beat) begin
        wr_data_comb[sc_off_lo +: 32] = sc_wdata_lo;
        wr_strb_comb[sc_lane_q +: 4]  = (sc_sel_q == 2'd1) ? 4'h0 : 4'hF;
      end else begin
        wr_data_comb[sc_off_hi +: 32] = sc_wdata_hi;
        wr_strb_comb[sc_lane_hi +: 4] = (sc_sel_q == 2'd0) ? 4'h0 : 4'hF;
      end
    end
  end

  // 读数据转发（组合；请求方看"整批 last"）
  logic rd_last_beat;
  assign rd_last_beat = (rd_rem_q == 32'd1);

  assign ev_rd_data    = m_axi_rdata;
  assign ev_rd_valid   = (st == S_RD_DATA) && (rd_kind_q == K_EV)   && m_axi_rvalid && m_axi_rready;
  assign ev_rd_last    = ev_rd_valid && rd_last_beat;

  assign scan_rd_data  = m_axi_rdata;
  assign scan_rd_valid = (st == S_RD_DATA) && (rd_kind_q == K_SCAN) && m_axi_rvalid;
  assign scan_rd_last  = scan_rd_valid && rd_last_beat;

  assign aps_rd_data   = m_axi_rdata;
  assign aps_rd_valid  = (st == S_RD_DATA) && (rd_kind_q == K_APS)  && m_axi_rvalid;
  assign aps_rd_last   = aps_rd_valid && rd_last_beat;

  assign out_wr_gnt    = (st == S_IDLE) && out_wr_req && !out_req_seen;   // 被接收指示（接受当拍）
  assign outstanding_cnt = (st != S_IDLE) ? 32'd1 : 32'd0;

  // ---------------------------------------------------------------- 主状态机
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      st            <= S_IDLE;
      m_axi_arvalid <= 1'b0;
      m_axi_awvalid <= 1'b0;
      m_axi_wvalid  <= 1'b0;
      m_axi_wlast   <= 1'b0;
      rd_addr_q     <= 64'h0;
      rd_rem_q      <= 32'h0;
      rd_kind_q     <= K_EV;
      rd_active     <= 1'b0;
      sc_addr_q     <= 64'h0;
      sc_sel_q      <= 2'd0;
      sc_rdata_lo   <= 32'h0;
      sc_rdata_hi   <= 32'h0;
      sc_rd_val     <= 1'b0;
      sc_done       <= 1'b0;
      sc_gnt        <= 1'b0;
      out_wr_done   <= 1'b0;
      axi_err_code  <= 4'd0;
      wr_is_sc      <= 1'b0;
      wr_addr_q     <= 64'h0;
      wr_size_q     <= 3'd0;
      wr_data_q     <= {DATA_W{1'b0}};
      wr_strb_q     <= {DATA_W/8{1'b0}};
    end else begin
      // 默认清脉冲
      sc_rd_val   <= 1'b0;
      sc_done     <= 1'b0;
      sc_gnt      <= 1'b0;
      out_wr_done <= 1'b0;

      // 电平型请求撤销后，允许下一次接受
      if (!sc_req)     sc_req_seen  <= 1'b0;
      if (!out_wr_req) out_req_seen <= 1'b0;

      case (st)
        // ------------------------------------------------ 仲裁
        S_IDLE: begin
          if (sc_req && !sc_req_seen) begin        // 最高优先（每请求只接受一次）
            sc_rd_addr_q <= sc_addr;               // 4B 对齐：4B × 2 beat 精确覆盖 lo/hi
            sc_addr_q    <= sc_addr;
            sc_lane_q    <= sc_addr[4:0];          // 字节通道（AXI4 窄传输对齐）
            sc_sel_q     <= sc_word_sel;
            sc_beat      <= 1'b0;
            sc_gnt       <= 1'b1;                  // 接受请求
            sc_req_seen  <= 1'b1;
            st           <= S_SC_AR;
          end else if (out_wr_req && !out_req_seen) begin
            wr_is_sc  <= 1'b0;
            wr_addr_q <= out_wr_addr;
            wr_size_q <= 3'($clog2(BEAT_BYTES));
            wr_data_q <= out_wr_data;
            wr_strb_q <= out_wr_strb;
            out_req_seen <= 1'b1;
            st        <= S_WR_AW;
          end else if (rd_active) begin
            // 继续未完成的读：消费者就绪才发下一段，否则让出通道（避免背压死锁）
            if (rd_ready_ok) st <= S_RD_AR;
          end else if (ev_rd_req) begin
            rd_addr_q <= ev_rd_addr;
            rd_rem_q  <= ev_rd_beats;
            rd_kind_q <= K_EV;
            rd_active <= 1'b1;
            st        <= S_RD_AR;
          end else if (scan_rd_req) begin
            rd_addr_q <= scan_rd_addr;
            rd_rem_q  <= scan_rd_beats;
            rd_kind_q <= K_SCAN;
            rd_active <= 1'b1;
            st        <= S_RD_AR;
          end else if (aps_rd_req) begin
            rd_addr_q <= aps_rd_addr;
            rd_rem_q  <= 32'((32'(aps_rd_bytes) + 32'(BEAT_BYTES) - 32'd1) / 32'(BEAT_BYTES));
            rd_kind_q <= K_APS;
            rd_active <= 1'b1;
            st        <= S_RD_AR;
          end
        end

        // ------------------------------------------------ 读：发 AR（等握手到位再退出）
        S_RD_AR: begin
          m_axi_araddr  <= rd_addr_q;
          m_axi_arlen   <= seg_len;               // 按通道类型分段（见 seg_len 策略）
          m_axi_arsize  <= 3'($clog2(BEAT_BYTES));
          m_axi_arvalid <= 1'b1;
          if (m_axi_arvalid && m_axi_arready) begin   // arvalid 已为 1 才判握手
            m_axi_arvalid <= 1'b0;
            st            <= S_RD_DATA;
          end
        end

        // ------------------------------------------------ 读：接收/转发数据
        S_RD_DATA: begin
          if (m_axi_rvalid && m_axi_rready) begin
            rd_addr_q <= rd_addr_q + 64'(BEAT_BYTES);
            rd_rem_q  <= rd_rem_q - 32'd1;
            if (m_axi_rlast) begin
              if (rd_last_beat) begin
                rd_active <= 1'b0;                     // 整批完成
                st        <= S_IDLE;
              end else begin
                st <= S_IDLE;                          // 段间返回仲裁（可插入 SC/写）
              end
            end
          end
        end

        // ------------------------------------------------ SC：读 16B → 回数据 → 写回
        S_SC_AR: begin
          m_axi_araddr  <= sc_rd_addr_q;
          m_axi_arlen   <= 8'd0;                       // 每次 1 beat（lo/hi 独立事务，避免 4KB 跨界）
          m_axi_arsize  <= 3'd2;                       // 4 字节
          m_axi_arvalid <= 1'b1;
          if (m_axi_arvalid && m_axi_arready) begin
            m_axi_arvalid <= 1'b0;
            st            <= S_SC_DATA;
          end
        end

        S_SC_DATA: begin
          if (m_axi_rvalid && m_axi_rready) begin
            if (!sc_beat) begin
              sc_rdata_lo <= m_axi_rdata[sc_off_lo +: 32];   // 第 1 次事务 = lo（按字节通道取）
              sc_beat     <= 1'b1;
              sc_rd_addr_q<= sc_rd_addr_q + 64'd4;           // 独立事务：第二次读地址
              st          <= S_SC_AR;                        // 再发一个单 beat AR
            end else begin
              sc_rdata_hi <= m_axi_rdata[sc_off_hi +: 32];   // 第 2 次事务 = hi
              sc_rd_val   <= 1'b1;                     // 引擎据此算新值
              wr_is_sc    <= 1'b1;
              wr_addr_q   <= sc_addr_q;
              wr_size_q   <= 3'd2;
              sc_beat     <= 1'b0;                     // 写阶段复用
              st          <= S_WR_AW;                  // 下拍采样引擎更新后的 wdata
            end
          end
        end

        // ------------------------------------------------ 写：AW
        S_WR_AW: begin
          m_axi_awaddr  <= wr_addr_q;
          m_axi_awlen   <= 8'd0;                        // 每次 1 beat（SC 的 lo/hi 独立事务，避免 4KB 跨界）
          m_axi_awsize  <= wr_size_q;
          m_axi_awvalid <= 1'b1;
          if (m_axi_awvalid && m_axi_awready) begin
            m_axi_awvalid <= 1'b0;
            // 采样写数据（SC：此时引擎已更新 wdata）
            m_axi_wdata   <= wr_data_comb;
            m_axi_wstrb   <= wr_strb_comb;
            m_axi_wlast   <= 1'b1;                      // 单 beat
            m_axi_wvalid  <= 1'b1;
            st            <= S_WR_W;
          end
        end

        // ------------------------------------------------ 写：W（SC 为 2 beat）
        S_WR_W: begin
          if (m_axi_wvalid && m_axi_wready) begin
            m_axi_wvalid <= 1'b0;
            m_axi_wlast  <= 1'b0;
            st           <= S_WR_RESP;
          end
        end

        // ------------------------------------------------ 写：B
        S_WR_RESP: begin
          if (m_axi_bvalid) begin
            if (wr_is_sc && !sc_beat) begin
              sc_beat   <= 1'b1;                        // 第二次独立单 beat 写（hi）
              wr_addr_q <= sc_addr_q + 64'd4;
              st        <= S_WR_AW;
            end else begin
              if (wr_is_sc) begin
                sc_done <= 1'b1;
                sc_beat <= 1'b0;
              end else begin
                out_wr_done <= 1'b1;
              end
              st <= S_IDLE;
            end
          end
        end

        default: st <= S_IDLE;
      endcase

      // ------------------------------------------------ 错误汇总
      if (m_axi_bvalid && (m_axi_bresp != 2'b00)) axi_err_code <= `ERR_AXI;
      if (m_axi_rvalid && (m_axi_rresp != 2'b00)) axi_err_code <= `ERR_AXI;
    end
  end

  // TODO(rtl): 多未完成事务队列（ID 分配 / 请求跟踪 / 响应归位）——吞吐优化，
  //            数值语义与串行版一致（见 docs/高吞吐微架构.md）。
  // TODO(rtl): 输出写按 beat 逐次请求（本版）；后续可合并为多 beat 突发。
  assign scan_rd_ack = 1'b0;   // 串行基线不实现 ack（保持原行为）
endmodule
