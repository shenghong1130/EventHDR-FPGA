// ============================================================================
// axi_protocol_checker_lite —— 轻量 AXI4 协议检查器（被动 monitor，纯 SV）
//
//   用途：ModelSim 下替代 Xilinx AXI VIP（VIP 依赖 xsim + DPI-C，本项目不可用）。
//         只监听不驱动，挂在 DUT 的 M_AXI 上即可。
//
//   覆盖规则（AXI4 规范）：
//     ① VALID 稳定性：AW/AR/W 的 VALID 拉高后、在 READY 之前不得撤销，且载荷稳定
//     ② burst 不跨 4KB：addr[11:0] + (len+1)×bytes ≤ 4096
//     ③ 读写 beat 数与 len 配平：rlast/wlast 必须恰在最后一拍；不得多/少
//     ④ B 响应数与 AW 数配平（结束时检查）
//
//   违反 → 打印 [pc] ERR 并累计 err_cnt（TB 在结尾读取并纳入判定）
// ============================================================================
module axi_protocol_checker_lite #(
  parameter int ADDR_W = 64,
  parameter int DATA_W = 256
)(
  input logic clk,
  input logic reset_n,

  input logic [ADDR_W-1:0]  m_awaddr,
  input logic [7:0]         m_awlen,
  input logic [2:0]         m_awsize,
  input logic               m_awvalid,
  input logic               m_awready,

  input logic [DATA_W-1:0]  m_wdata,
  input logic [DATA_W/8-1:0] m_wstrb,
  input logic               m_wlast,
  input logic               m_wvalid,
  input logic               m_wready,

  input logic               m_bvalid,
  input logic               m_bready,

  input logic [ADDR_W-1:0]  m_araddr,
  input logic [7:0]         m_arlen,
  input logic [2:0]         m_arsize,
  input logic               m_arvalid,
  input logic               m_arready,

  input logic               m_rvalid,
  input logic               m_rlast,
  input logic               m_rready,

  output int err_cnt
);
  localparam int SW = DATA_W/8;

  int errs = 0;

  // ---------------- ① VALID 稳定性（挂起标志 + 载荷快照）
  logic        aw_pend, ar_pend, w_pend;
  logic [63:0] aw_a_q, ar_a_q;
  logic [7:0]  aw_l_q, ar_l_q;
  logic [2:0]  aw_s_q, ar_s_q;
  logic [DATA_W-1:0]   w_d_q;
  logic [DATA_W/8-1:0] w_s_q;
  logic        w_last_q;

  // ---------------- ③ beat 计数
  int          r_rem;                 // 读：剩余 beat 数（-1 表示空闲）
  int          w_rem;                 // 写：剩余 beat 数
  logic        r_busy, w_busy;

  // ---------------- ④ B 配平
  int          aw_cnt, b_cnt;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      aw_pend <= 1'b0; ar_pend <= 1'b0; w_pend <= 1'b0;
      r_busy  <= 1'b0; w_busy  <= 1'b0;
      r_rem   <= 0;    w_rem   <= 0;
      aw_cnt  <= 0;    b_cnt   <= 0;
      errs    <= 0;
    end else begin
      // ---------------- ① AW 稳定性
      if (aw_pend && !(m_awvalid && m_awready)) begin
        if (!m_awvalid || (m_awaddr !== aw_a_q) || (m_awlen !== aw_l_q) || (m_awsize !== aw_s_q)) begin
          errs <= errs + 1;
          $display("[pc] ERR AW unstable @%0t: valid=%b addr=%h(exp %h) len=%0d(exp %0d)",
                   $time, m_awvalid, m_awaddr, aw_a_q, m_awlen, aw_l_q);
        end
      end
      if (m_awvalid && !m_awready) begin
        aw_pend <= 1'b1; aw_a_q <= m_awaddr; aw_l_q <= m_awlen; aw_s_q <= m_awsize;
      end else aw_pend <= 1'b0;

      // ---------------- ① AR 稳定性
      if (ar_pend && !(m_arvalid && m_arready)) begin
        if (!m_arvalid || (m_araddr !== ar_a_q) || (m_arlen !== ar_l_q) || (m_arsize !== ar_s_q)) begin
          errs <= errs + 1;
          $display("[pc] ERR AR unstable @%0t: valid=%b addr=%h(exp %h) len=%0d(exp %0d)",
                   $time, m_arvalid, m_araddr, ar_a_q, m_arlen, ar_l_q);
        end
      end
      if (m_arvalid && !m_arready) begin
        ar_pend <= 1'b1; ar_a_q <= m_araddr; ar_l_q <= m_arlen; ar_s_q <= m_arsize;
      end else ar_pend <= 1'b0;

      // ---------------- ① W 稳定性
      if (w_pend && !(m_wvalid && m_wready)) begin
        if (!m_wvalid || (m_wdata !== w_d_q) || (m_wstrb !== w_s_q) || (m_wlast !== w_last_q)) begin
          errs <= errs + 1;
          $display("[pc] ERR W unstable @%0t", $time);
        end
      end
      if (m_wvalid && !m_wready) begin
        w_pend <= 1'b1; w_d_q <= m_wdata; w_s_q <= m_wstrb; w_last_q <= m_wlast;
      end else w_pend <= 1'b0;

      // ---------------- ② + ③ 写：AW 握手（4KB 检查 + 载入 beat 计数）
      if (m_awvalid && m_awready) begin
        int unsigned total;
        total = (int'(m_awlen) + 1) * (1 << m_awsize);
        if ((m_awaddr[11:0] + total) > 4096) begin
          errs <= errs + 1;
          $display("[pc] ERR AW crosses 4KB @%0t: addr=%h len=%0d size=%0d",
                   $time, m_awaddr, m_awlen, m_awsize);
        end
        aw_cnt <= aw_cnt + 1;
        w_rem  <= int'(m_awlen);
        w_busy <= 1'b1;
      end

      // ② + ③ 读：AR 握手
      if (m_arvalid && m_arready) begin
        int unsigned total;
        total = (int'(m_arlen) + 1) * (1 << m_arsize);
        if ((m_araddr[11:0] + total) > 4096) begin
          errs <= errs + 1;
          $display("[pc] ERR AR crosses 4KB @%0t: addr=%h len=%0d size=%0d",
                   $time, m_araddr, m_arlen, m_arsize);
        end
        r_rem  <= int'(m_arlen);
        r_busy <= 1'b1;
      end

      // ---------------- ③ 读 beat 配平
      if (m_rvalid && m_rready) begin
        if (!r_busy) begin
          errs <= errs + 1;
          $display("[pc] ERR R beat without AR @%0t", $time);
        end else begin
          if (m_rlast && (r_rem != 0)) begin
            errs <= errs + 1;
            $display("[pc] ERR rlast early @%0t: rem=%0d", $time, r_rem);
          end
          if (!m_rlast && (r_rem == 0)) begin
            errs <= errs + 1;
            $display("[pc] ERR missing rlast @%0t", $time);
          end
          if (r_rem == 0) r_busy <= 1'b0;
          else            r_rem  <= r_rem - 1;
        end
      end

      // ---------------- ③ 写 beat 配平
      if (m_wvalid && m_wready) begin
        if (m_wlast && (w_rem != 0)) begin
          errs <= errs + 1;
          $display("[pc] ERR wlast early @%0t: rem=%0d", $time, w_rem);
        end
        if (!m_wlast && (w_rem == 0)) begin
          errs <= errs + 1;
          $display("[pc] ERR missing wlast @%0t", $time);
        end
        if (w_rem == 0) w_busy <= 1'b0;
        else            w_rem  <= w_rem - 1;
      end

      // ---------------- ④ B 配平
      if (m_bvalid && m_bready) b_cnt <= b_cnt + 1;
    end
  end

  assign err_cnt = errs;

  // 结束前的配平检查（TB 可在 $finish 前读取；此处用 final 打印提示）
  final begin
    if (b_cnt != aw_cnt)
      $display("[pc] ERR B count (%0d) != AW count (%0d)", b_cnt, aw_cnt);
    if (errs == 0)
      $display("[pc] AXI protocol check: CLEAN (0 violations)");
    else
      $display("[pc] AXI protocol check: %0d VIOLATIONS", errs);
  end

endmodule
