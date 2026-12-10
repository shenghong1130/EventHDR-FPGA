// ============================================================================
// accum_engine —— 累加引擎（区带分片 + int32 饱和读改写）
//
//   分片：engine_id = (y >> BAND_SHIFT) % NUM_ENGINES
//         → 同一像素只由一个引擎处理，跨引擎零冲突
//   合并：同一事件的 bin_L / bin_L+1 在 HWC 下地址相差 4B，合并为一次 16B 读改写
//   饱和：读回值 + 增量 经 sat_add32（与 Python 参考的 int32 饱和一致），置 sat_flag
//
//   体素地址（HWC，int32 Q12）：addr = scratch_base + (((y*OUT_W + x)*NUM_BINS) + bin) * 4
//
//   事务语义（当前实现）：单未完成 RMW —— 发请求(带增量寄存) → 等 rmw_done(带回读值)
//   → 组合饱和加法 → 写回。冲突转发表为后续吞吐优化（TODO），不改变数值语义。
// ============================================================================
`include "efhi_preprocess_defs.svh"

module accum_engine #(
  parameter int  ENGINE_ID       = 0,
  parameter int  BAND_SHIFT      = 3,
  parameter int  FWD_TBL_DEPTH   = 16,     // 冲突转发表项数（TODO: 片上合并）
  parameter int  MAX_OUTSTANDING = 1       // 当前实现为单未完成（数值正确性优先）
)(
  input  logic        clk,
  input  logic        reset_n,

  // ---------------- 事件输入（来自 evt_reader / q12_weight）
  input  logic        ev_valid,
  input  logic [15:0] ev_x,
  input  logic [15:0] ev_y,
  input  logic        ev_p,               // 1 = 正事件（+1）
  input  logic [2:0]  ev_bin_l,
  input  logic [12:0] ev_w_l,
  input  logic [11:0] ev_w_r,

  // ---------------- 配置
  input  logic [3:0]  num_engines,
  input  logic [63:0] scratch_base,
  input  logic [15:0] out_w,
  input  logic [15:0] out_h,

  // ---------------- 读改写请求（交 axi_master_mux 统一仲裁）
  output logic        rmw_req,
  output logic [63:0] rmw_addr,
  output logic [31:0] rmw_wdata_lo,       // 写回值（饱和后）
  output logic [31:0] rmw_wdata_hi,
  output logic [1:0]  rmw_word_sel,       // 0: 仅 lo, 1: 仅 hi, 2: 两者（合并 8B = lo+hi 两个 32bit 字）
  // ★2026-10-28 更正：原注释写"合并 16B"是错的。
  //   一个事件只碰 **2 个相邻 bin**（bin_l 与 bin_l+1），每个 bin = 4B
  //   （bin_addr = base + ((y*out_w+x)*BINS + bin_l) * 4，步进 4B）
  //   ⇒ word_sel=2'd2 时写 lo+hi 两个字 = **8B**，不是 16B。
  //   注意区分：一个**体素**是 5 个 bin = 20B，但一个**事件**只命中其中 2 个（权重非零的左右各一）。
  input  logic        rmw_gnt,
  input  logic [31:0] rmw_rdata_lo,
  input  logic [31:0] rmw_rdata_hi,
  input  logic        rmw_done,           // 读阶段完成（rdata 有效）
  input  logic        rmw_wr_done,        // 写回完成（mux sc_done）→ 清除 busy

  // ---------------- 状态
  output logic [31:0] acc_counted,
  output logic        sat_flag,
  output logic        idle                // 无未完成事务 → 收尾标识
);
  `include "efhi_arith_funcs.svh"

  // ---------------------------------------------------------------- 分片判断
  wire [3:0] band_id = 4'((ev_y >> BAND_SHIFT) % {12'b0, num_engines});
  wire       mine    = (band_id == 4'(ENGINE_ID)) && (num_engines != 4'd0);

  // ---------------------------------------------------------------- 地址与增量
  wire [63:0] bin_addr = scratch_base + 64'((32'(ev_y) * 32'(out_w) + 32'(ev_x)) * `EFHI_NUM_BINS
                                            + 32'(ev_bin_l)) * 4;

  wire signed [31:0] inc_l = ev_p ? $signed({19'b0, ev_w_l}) : -$signed({19'b0, ev_w_l});
  wire signed [31:0] inc_r = ev_p ? $signed({20'b0, ev_w_r}) : -$signed({20'b0, ev_w_r});

  logic signed [31:0] inc_l_q, inc_r_q;    // 随事务寄存的增量（RMW 回写用）
  logic               busy_q;

  wire left_ok  = (ev_w_l != 13'd0);
  wire right_ok = (ev_bin_l < 3'd4) && (ev_w_r != 12'd0);

  // ---------------------------------------------------------------- 请求生成
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rmw_req      <= 1'b0;
      rmw_addr     <= 64'h0;
      rmw_wdata_lo <= 32'h0;
      rmw_wdata_hi <= 32'h0;
      rmw_word_sel <= 2'd0;
      inc_l_q      <= 32'sd0;
      inc_r_q      <= 32'sd0;
      busy_q       <= 1'b0;
      acc_counted  <= 32'h0;
      sat_flag     <= 1'b0;
    end else begin
      // 请求保持到整个 RMW 完成（rmw_wr_done）：写回阶段 mux 仍需从汇聚路径取更新的回写值，
      // 若在 gnt 时提前撤下 req，汇聚输出会归零 → 写入 0。
      if (rmw_wr_done) rmw_req <= 1'b0;

      // 发起 RMW（单未完成：忙时不接新事件）
      if (ev_valid && mine && !busy_q && (left_ok || right_ok)) begin
        rmw_req      <= 1'b1;
        rmw_addr     <= bin_addr;
        rmw_wdata_lo <= inc_l[31:0];        // 首发为纯增量；回写时改含读回值
        rmw_wdata_hi <= inc_r[31:0];
        rmw_word_sel <= (left_ok && right_ok) ? 2'd2 : (left_ok ? 2'd0 : 2'd1);
        inc_l_q      <= inc_l;
        inc_r_q      <= inc_r;
        busy_q       <= 1'b1;
        acc_counted  <= acc_counted + 32'd1;
      end

      // RMW 回读 → int32 饱和 → 更新写回值（busy 保持到写回完成）
      if (rmw_done) begin
        logic [32:0] rl, rh;
        rl = sat_add32($signed(rmw_rdata_lo), (rmw_word_sel == 2'd1) ? 32'sd0 : inc_l_q);
        rh = sat_add32($signed(rmw_rdata_hi), (rmw_word_sel == 2'd0) ? 32'sd0 : inc_r_q);
        rmw_wdata_lo <= rl[31:0];
        rmw_wdata_hi <= rh[31:0];
        if (rl[32] | rh[32]) sat_flag <= 1'b1;      // → ERROR_CODE=2
      end

      // 写回完成（mux sc_done）→ 释放 busy，可接下一事件
      if (rmw_wr_done) busy_q <= 1'b0;
    end
  end

  assign idle = ~busy_q;

  // TODO(rtl): 冲突转发表（FWD_TBL_DEPTH 项）——命中时在片上合并、不发 DDR；
  //            表满逐出时按序 RMW。目标命中率 ≥ 50%（见 docs/带宽与时序预算.md）。
  // TODO(rtl): 多未完成（MAX_OUTSTANDING > 1）——需按地址保序或冲突转发。
  // TODO(rtl): int32 饱和的精确复位路径：本模块置 sat_flag 后由 top 汇总为 ERROR_CODE=2。
endmodule
