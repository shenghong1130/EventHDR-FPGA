// ============================================================================
// scratch_clear —— scratch（累加器）清零引擎（WP1）
//
//   目的：把"清 scratch"从 PS/A53 搬进 IP。
//     · 现状：PS 用 volatile uint32 逐字写清两面共 19.2 MB，实测 72.0 ms（267 MB/s）
//             ⇒ 占端到端 183 ms 的 39%，是最大单项。
//     · 本模块：由 IP 在**本窗累加之前**清本窗那一面（ping-pong 语义不变），
//       清零只占主口写通道，不与事件读并行 ⇒ 预计 3~6 ms（9.6 MB @ 32B/拍 @100MHz
//       的下限是 3 ms，实际受 DDR 写带宽约束）。
//
//   走主口 OUT 写通道（复用 quant/LDR 的写通路），用"多拍 burst + 全零"模式：
//     · 每笔最多 128 拍 = 4 KB（AXI 规则：burst 不得跨 4 KB ⇒ 4 KB 对齐起点正好整段）
//     · 9.6 MB / 4 KB = 2344 笔 ⇒ 事务开销可忽略（若按 32 B/笔 = 30 万笔，
//       真板 B 延迟 149~2047 拍、写 FIFO 仅 16 笔在飞 ⇒ 要 ~37 ms，得不偿失）
//     · 数据恒 0、strb 恒 1（由主口按 out_wr_zero 生成）
//
//   请求契约（与主口一致）：**电平"低→高"表示新的一笔**——
//     收到 gnt 后必须把 wr_req 拉低至少 1 拍再拉高下一笔，
//     否则主口的 out_req_seen 去重会挡住下一笔（见 docs/主管评审规范 #14）。
//
//   全部寄存器带复位（新增数组/寄存器未复位 ⇒ X 污染，历史教训）。
// ============================================================================
`include "efhi_preprocess_defs.svh"

module scratch_clear #(
  parameter int DATA_W    = 256,     // 与主口一致（32 B/beat）
  parameter int MAX_BEATS = 128      // 单笔最大拍数（128×32 B = 4 KB）
)(
  input  logic        clk,
  input  logic        reset_n,

  input  logic        start,        // 1 拍脉冲
  input  logic [63:0] base,         // 清零起始字节地址（32 B 对齐）
  input  logic [31:0] len,          // 清零字节数（32 B 对齐；不足 32 B 的尾部不清）

  // ---- 写请求（接主口 OUT 写通道）----
  output logic        wr_req,
  output logic [63:0] wr_addr,
  output logic [7:0]  wr_beats,     // 本笔拍数（1..MAX_BEATS）
  output logic        wr_zero,      // 1 = 全零写（数据恒 0、strb 恒 1）
  input  logic        wr_gnt,       // 主口已接受本笔

  output logic        busy,
  output logic        done,         // 1 拍脉冲（全部清完）
  output logic [31:0] cycles,       // 实际耗时拍数（app 打点用）
  output logic [31:0] beats_issued  // 已发 beat 数（与 len/32 配平自证）
);

  localparam int BEAT_B = DATA_W/8;                 // 32 B/beat
  localparam int MAX_B  = (MAX_BEATS > 255) ? 255 : MAX_BEATS;

  typedef enum logic [1:0] { S_IDLE, S_REQ, S_WAIT, S_GAP } st_e;
  st_e st;

  logic [63:0] cur_addr_q;
  logic [31:0] cur_len_q;
  logic [7:0]  cur_beats_q;      // 上一笔的拍数（仅供观测）
  logic [7:0]  pend_beats_q;    // ★本笔（已发出、待受理确认）的拍数 —— 推进地址/长度要用它
  logic [31:0] cyc_q;

  // ---- 本笔拍数：不跨 4 KB、且不超过剩余长度 --------------------------------------
  wire [31:0] len_b  = cur_len_q >> 5;                                  // 剩余 beat 数
  wire [13:0] to_4k = 14'h1000 - cur_addr_q[11:0];                       // 到下一个 4 KB 界的字节数
  wire [31:0] max_b_4k = (to_4k >= 14'd32) ? (32'(to_4k) >> 5) : 32'd1;  // 4 KB 界允许的 beat 数
  wire [31:0] beats_calc = (len_b < max_b_4k) ? len_b
                        : ((max_b_4k > 32'(MAX_B)) ? 32'(MAX_B) : max_b_4k);
  wire [7:0]  beats_nxt = (beats_calc == 32'd0) ? 8'd1 : 8'(beats_calc);

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      st           <= S_IDLE;
      wr_req       <= 1'b0;
      wr_addr      <= 64'h0;
      wr_beats     <= 8'd1;
      wr_zero      <= 1'b0;
      busy         <= 1'b0;
      done         <= 1'b0;
      cycles       <= 32'd0;
      beats_issued <= 32'd0;
      cur_addr_q   <= 64'h0;
      cur_len_q    <= 32'd0;
      cur_beats_q  <= 8'd1;
      pend_beats_q<= 8'd1;
      cyc_q        <= 32'd0;
    end else begin
      // ★ done 采用**电平**语义（保持到下一次 start），不用 1 拍脉冲：
      //   上层（top 的 T_CLEAR 状态机与 STATUS.bit6）都在时钟沿采样，
      //   1 拍脉冲会被 NBA 时序漏掉（实测：清零完成了但 STATUS.bit6 不置位）。
      cyc_q <= cyc_q + 32'd1;

      case (st)
        S_IDLE: begin
          if (start) begin
            cur_addr_q   <= base;
            cur_len_q    <= {len[31:5], 5'b0};      // 向下取整到 32 B
            cur_beats_q  <= 8'd1;
            pend_beats_q <= 8'd1;
            beats_issued <= 32'd0;
            cyc_q        <= 32'd0;
            busy         <= 1'b1;
            done         <= 1'b0;                   // ★ 新一轮开始 ⇒ 清 done 电平
            st           <= S_REQ;
          end
        end

        // ---- 发起一笔（电平拉高，直到 gnt）----
        S_REQ: begin
          if (cur_len_q == 32'd0) begin              // 已清完
            busy <= 1'b0;
            done <= 1'b1;
            cycles <= cyc_q;
            st    <= S_IDLE;
          end else begin
            wr_req   <= 1'b1;
            wr_addr  <= cur_addr_q;
            wr_beats <= beats_nxt;
            pend_beats_q <= beats_nxt;              // ★ 锁存本笔拍数（受理后用它推进地址/长度）
            wr_zero  <= 1'b1;                       // ★ 全零写（主口按此生成数据/strb）
            st       <= S_WAIT;
          end
        end

        // ---- 等主口受理 ----
        S_WAIT: begin
          if (wr_gnt) begin
            // ★ 用 pend_beats_q（本笔）推进，不是 cur_beats_q（上一笔）——否则每笔只推进 1 拍
            cur_addr_q   <= cur_addr_q + 64'(pend_beats_q) * 64'(BEAT_B);
            cur_len_q    <= cur_len_q  - 32'(pend_beats_q) * 32'(BEAT_B);
            cur_beats_q  <= pend_beats_q;
            beats_issued <= beats_issued + 32'(pend_beats_q);
            wr_req       <= 1'b0;                   // ★ 撤请求（"低→高 = 新一笔"契约）
            st           <= S_GAP;                  // 至少 1 拍低电平，再发下一笔
          end
        end

        // ---- 空拍（保证 wr_req 至少低 1 拍）----
        S_GAP: st <= S_REQ;

        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
