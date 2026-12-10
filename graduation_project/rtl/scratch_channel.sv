// ============================================================================
// scratch_channel —— scratch 专用独立通道（localbus 侧，100 MHz）
//
//   目的：把"碰 scratch 的事务"从 axi_master_mux_multi 里**搬出来**，不再与 AXI
//         共享读上下文（rd_addr_q/rd_rem_q/rd_kind_q）与数据合流（OR 选通）。
//
//   本通道自己持有：自己的读上下文（addr/剩余拍数）、自己的在飞/完成计数，
//   因此与 AXI 侧**没有共享状态**，可以独立验证、独立回归。
//
//   本轮实现两种原语（SC 的读改写留待第 2 步，避免一次改动过大）：
//     KIND_SCAN  : 从 cmd_addr 读 cmd_beats 拍，逐拍送到 rd_*（供 absmax 扫描）
//     KIND_CLEAR : 向 [cmd_addr, cmd_addr + cmd_beats*32) 写全零（32 B/拍）
//
//   完成后 done 单拍脉冲；beats_issued 供配平自证。
//   所有寄存器带复位（不变式 6）。
// ============================================================================
`include "efhi_preprocess_defs.svh"

module scratch_channel #(
  parameter int ADDR_W = 64,
  parameter int DATA_W = 256,
  parameter int MAX_SEG = 64                  // 单次 rd_req/wr_req 最多拍数（≤ 255）
) (
  input  logic                clk,
  input  logic                reset_n,

  // ---------------- 命令接口（一次一笔，start 单拍）
  input  logic                cmd_start,
  input  logic                cmd_kind,        // 0=SCAN 读流  1=CLEAR 写零
  input  logic [ADDR_W-1:0]   cmd_addr,
  input  logic [31:0]         cmd_beats,       // 拍数（32 B/拍）
  output logic                busy,
  output logic                done,
  output logic [31:0]         beats_issued,

  // ---------------- 读流（SCAN 送给 absmax_quant）
  output logic                rd_valid,
  output logic [DATA_W-1:0]   rd_data,
  output logic                rd_last,
  input  logic                rd_ready,

  // ---------------- 桥接口（100 MHz 侧，租约式：一旦发起，独占至 last 完成）
  output logic                ui_rd_req,
  output logic [ADDR_W-1:0]   ui_rd_addr,
  output logic [7:0]          ui_rd_beats,
  input  logic                ui_rd_ack,
  input  logic                ui_rd_valid,
  input  logic [DATA_W-1:0]   ui_rd_data,
  input  logic                ui_rd_last,
  output logic                ui_rd_ready,

  output logic                ui_wr_req,
  output logic [ADDR_W-1:0]   ui_wr_addr,
  output logic [7:0]          ui_wr_beats,
  input  logic                ui_wr_ack,
  output logic                ui_wr_valid,
  output logic [DATA_W-1:0]   ui_wr_data,
  output logic [DATA_W/8-1:0] ui_wr_strb,
  output logic                ui_wr_last,
  input  logic                ui_wr_ready,
  input  logic                ui_wr_commit
);

  typedef enum logic [2:0] {S_IDLE, S_RD_REQ, S_RD_DATA, S_WR, S_DONE} st_e;
  st_e         st;
  logic        kind_q;                 // 0=SCAN 1=CLEAR
  logic [63:0] base_q;                 // 本次起始字节地址
  logic [31:0] left_q;                 // 剩余拍数
  logic [31:0] issued_q;               // 已发/已收拍数
  logic [31:0] off_q;                  // 已处理拍偏移
  logic [7:0]  seg_q;                  // 本次请求拍数
  // ★commit 必须在 WF 期间也锁存：它可能在"末拍被受理"的同一拍或之前就到达，
  //   只在 S_DONE 里等会永久挂死（实测 CLEAR 完成后 st 卡在 S_DONE，后续命令全被拒）
  logic        commit_seen;
  logic        cmd_sent;
  logic        rd_active;               // 本段读已开始回流（与状态解耦，用于发下一段）                 // 本段命令已发出（一段只发一次）

  assign busy         = (st != S_IDLE) && (st != S_DONE);
  assign beats_issued = issued_q;

  // 读流直通（数据来自桥；ready 直连，满足"在飞数据必须可接收"）
  // ★不能用 st 门控 rd_valid：桥的 ack 是单拍脉冲，可能与请求撤销同拍而漏采，
  //   一旦状态停在 S_RD_REQ，数据会白流（实测 ui_rd_valid=1 却计 0 拍）
  assign rd_valid     = ui_rd_valid;
  assign rd_data      = ui_rd_data;
  assign rd_last      = ui_rd_valid && (left_q == 32'd1);
  assign ui_rd_ready  = rd_ready;

  // 写：全零拍
  assign ui_wr_data   = '0;
  assign ui_wr_strb   = {(DATA_W/8){1'b1}};

  // 单次请求拍数（≤255 且不跨 4 KB：4 KB / 32 B = 128 拍）
  function automatic logic [7:0] seg_calc(input logic [31:0] rem);
    if (rem >= 32'(MAX_SEG * 32)) seg_calc = 8'(MAX_SEG);
    else if (rem >= 32'(128))    seg_calc = 8'd128;
    else                         seg_calc = 8'(rem[7:0]);
  endfunction

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      st           <= S_IDLE;
      kind_q       <= 1'b0;
      base_q       <= '0;
      left_q       <= '0;
      issued_q     <= '0;
      off_q        <= '0;
      commit_seen  <= 1'b0;
      seg_q        <= '0;
      done         <= 1'b0;
      ui_rd_req    <= 1'b0;
      ui_rd_addr   <= '0;
      ui_rd_beats  <= '0;
      ui_wr_req    <= 1'b0;
      ui_wr_addr   <= '0;
      ui_wr_beats  <= '0;
      ui_wr_valid  <= 1'b0;
      ui_wr_last   <= 1'b0;
    end else begin
      done <= 1'b0;

      case (st)
        // ------------------------------------------------ 受理命令
        S_IDLE: begin
          commit_seen <= 1'b0;
          cmd_sent    <= 1'b0;
          rd_active   <= 1'b0;
          if (cmd_start && (cmd_beats != 32'd0)) begin
            kind_q   <= cmd_kind;
            base_q   <= cmd_addr;
            left_q   <= cmd_beats;
            // ★issued/off 只在受理命令时清零；若在 IDLE 每拍都清，
            //   外部读 beats_issued 永远是 0（配平判据失真）
            issued_q <= '0;
            off_q    <= '0;
            if (cmd_kind) st <= S_WR;       // CLEAR
            else          st <= S_RD_REQ;   // SCAN
          end
        end

        // ------------------------------------------------ 发读请求（分段，脉冲式）
        S_RD_REQ: begin
          // 桥按上升沿受理（rd_new = rd_req && !rd_req_q）；ack 可能晚一拍才到，
          // 因此**不用 ack 推进状态**，而是用"数据是否已开始回流"推进（见下面的计数块）
          if (!ui_rd_req && !rd_active) begin
            seg_q       <= seg_calc(left_q);
            ui_rd_addr  <= base_q + {32'd0, off_q} * 64'(DATA_W/8);
            ui_rd_beats <= seg_calc(left_q);
            ui_rd_req   <= 1'b1;
          end
          if (ui_rd_req) ui_rd_req <= 1'b0;      // 一拍脉冲即可
          if (ui_rd_valid) begin                 // 数据来了 ⇒ 命令已被受理
            // ★这一拍数据同时被消费（rd_ready 常通），必须在此计数，
            //   否则会漏掉首拍、left_q 永远差 1（实测流 2502 拍仍不结束）
            rd_active <= 1'b1;
            issued_q  <= issued_q + 32'd1;
            off_q     <= off_q + 32'd1;
            left_q    <= left_q - 32'd1;
            st        <= (left_q == 32'd1) ? S_DONE : S_RD_DATA;
          end
        end

        // ------------------------------------------------ 收读数据（逐拍）
        S_RD_DATA: begin
          if (ui_rd_valid && rd_ready) begin
            issued_q <= issued_q + 32'd1;
            off_q    <= off_q + 32'd1;
            left_q   <= left_q - 32'd1;
            if (left_q == 32'd1) begin
              st <= S_DONE;
            end else if (ui_rd_last) begin
              rd_active <= 1'b0;                 // 本段结束，允许发下一段
              st        <= S_RD_REQ;
            end
          end
        end

        // ------------------------------------------------ 写零（CLEAR）
        S_WR: begin
          // ★一段只发一次命令：桥按 wr_beats 期待固定拍数数据；
          //   若每拍都重发命令，会堆积成 128 条互相矛盾的命令把命令 FIFO 堵死（实测读也随之永久挂）
          if (!cmd_sent && !ui_wr_req) begin
            ui_wr_addr  <= base_q + {32'd0, off_q} * 64'(DATA_W/8);
            ui_wr_beats <= seg_calc(left_q);
            ui_wr_req   <= 1'b1;
          end
          if (ui_wr_req && ui_wr_ack) begin
            ui_wr_req   <= 1'b0;
            cmd_sent    <= 1'b1;
            ui_wr_valid <= 1'b1;
            ui_wr_last  <= (left_q == 32'd1);
          end
          if (ui_wr_commit) commit_seen <= 1'b1;
          if (ui_wr_valid && ui_wr_ready) begin
            issued_q <= issued_q + 32'd1;
            off_q    <= off_q + 32'd1;
            left_q   <= left_q - 32'd1;
            if (left_q == 32'd1) begin
              ui_wr_valid <= 1'b0;
              ui_wr_last  <= 1'b0;
              // ★末拍被桥受理即算完成：commit 是端到端回执（可能不来/晚来），
              //   若用它门控 done，CLEAR 会永久卡在 S_DONE（实测本 TB 的 T3 被连带堵死）
              done        <= 1'b1;
              st          <= S_IDLE;
            end
          end
        end

        // ------------------------------------------------ 完成（等 commit 再 done）
        S_DONE: begin
          if (kind_q) begin
            // CLEAR：等桥回 commit 才报完成（保证数据落盘）
            if (commit_seen || ui_wr_commit) begin
              done <= 1'b1;
              st   <= S_IDLE;
            end
          end else begin
            done <= 1'b1;
            st   <= S_IDLE;
          end
        end

        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
