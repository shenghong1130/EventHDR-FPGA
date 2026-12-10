// ============================================================================
//  tb_abs_reqhold —— 定向复现「读请求电平被 rd_valid 提前撤销」导致的永久死锁
//
//  DUT: absmax_quant
//  假 mux（mock）故意在"上一笔还在回数据"时延迟受理下一笔（+ACK_LAT 拍），
//  以模拟真机 mux 忙（rd_st=R_AR 等桥 ack / ifq_cnt>=4）的窗口。
//
//  期望（修复后）：+ACK_LAT=2 也能收满 elem_count/8 拍，done 置位 → PASS
//  修复前：第 2 笔请求的电平在"发出后的第一拍就被 rd_valid 清掉"，
//          mux 永远看不到该请求 ⇒ rq_out 卡 1、rd_cnt 少 32 拍、done 永不置位。
//
//  用法：
//    vlog -sv -work work_reqhold +incdir+rtl/rtl rtl/rtl/absmax_quant.sv \
//         rtl/rtl/quant_core.sv rtl/tb/tb_abs_reqhold.sv
//    vsim -c work_reqhold.tb_abs_reqhold -do "run -all; quit -f" +ACK_LAT=0   # 必须 PASS
//    vsim -c work_reqhold.tb_abs_reqhold -do "run -all; quit -f" +ACK_LAT=2   # 修复后必须 PASS
// ============================================================================
`timescale 1ns/1ps

module tb_abs_reqhold;
  localparam int DATA_W = 256;
  localparam int EPB    = 8;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic reset_n;
  logic start;
  logic [63:0] scratch_base, out_addr;
  logic [31:0] elem_count;
  logic legacy_round;

  logic          rd_req;
  logic [63:0]   rd_addr;
  logic [31:0]   rd_beats;
  logic [DATA_W-1:0] rd_data;
  logic          rd_valid, rd_last, rd_ack;

  logic          wr_req;
  logic [63:0]   wr_addr;
  logic [DATA_W-1:0] wr_data;
  logic [DATA_W/8-1:0] wr_strb;
  logic          wr_gnt, wr_done;

  logic [31:0] absmax, out_bytes;
  logic        busy, scan_done, done, clip_seen;

  // ---------------------------------------------------------------- DUT
  absmax_quant #(.DATA_W(DATA_W)) u_dut (
    .clk(clk), .reset_n(reset_n),
    .start(start), .scratch_base(scratch_base), .out_addr(out_addr),
    .elem_count(elem_count), .legacy_round(legacy_round),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_beats(rd_beats),
    .rd_data(rd_data), .rd_valid(rd_valid), .rd_last(rd_last), .rd_ack(rd_ack),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_data(wr_data), .wr_strb(wr_strb),
    .wr_gnt(wr_gnt), .wr_done(wr_done),
    .absmax(absmax), .out_bytes(out_bytes), .busy(busy),
    .scan_done(scan_done), .done(done), .clip_seen(clip_seen)
  );

  // ---------------------------------------------------------------- 参数
  int ack_lat;                  // 受理延迟（拍）—— 模拟 mux 忙
  int got_beats;                // 本 TB 实发拍数
  int rx_beats;                 // DUT 实收拍数（由 rd_valid 计）

  // ---------------------------------------------------------------- mock mux
  //  队列：已受理但还没发完的 burst（最多 4 笔）
  localparam int QD = 4;
  int          q_rem [0:QD-1];
  int          q_bp  [0:QD-1];   // 该 burst 的起始 beat 序号（造数据用）
  int          q_wp, q_rp, q_cnt;
  logic        req_seen;         // 电平去重（与真 mux 的 scan_req_seen 同构）
  int          ack_wait;
  logic        ack_q;
  logic        acc_now;          // ACK_LAT=0 时组合受理（贴近真 mux 的 scan_acc_hit）

  assign acc_now = (ack_lat == 0) && rd_req && !req_seen;
  assign rd_ack  = acc_now | ack_q;
  assign wr_gnt  = wr_req;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      ack_q <= 1'b0; req_seen <= 1'b0; ack_wait <= 0;
      q_wp <= 0; q_rp <= 0; q_cnt <= 0;
      rd_valid <= 1'b0; rd_last <= 1'b0; rd_data <= '0;
      got_beats <= 0; rx_beats <= 0;
      for (int i = 0; i < QD; i++) begin q_rem[i] = 0; q_bp[i] = 0; end
    end else begin
      ack_q <= 1'b0;

      // ---- 受理（ACK_LAT 拍延迟；ACK_LAT=0 走组合 acc_now）
      if (rd_req && !req_seen) begin
        if ((ack_lat == 0) || (ack_wait >= ack_lat)) begin
          ack_q    <= (ack_lat != 0);
          req_seen <= 1'b1;
          ack_wait <= 0;
          q_rem[q_wp] = int'(rd_beats);
          q_bp [q_wp] = got_beats;
          q_wp  <= (q_wp + 1) % QD;
          q_cnt <= q_cnt + 1;
          got_beats <= got_beats + int'(rd_beats);
        end else begin
          ack_wait <= ack_wait + 1;
        end
      end else if (!rd_req) begin
        req_seen <= 1'b0;
        ack_wait <= 0;
      end

      // ---- 数据回流（队首 burst 连续出数；与受理并行 ⇒ 形成"回数中受理新请求"窗口）
      if (q_cnt > 0) begin
        rd_valid <= 1'b1;
        rd_last  <= (q_rem[q_rp] == 1);
        // 数据图案：保持非零（避免走 M=0 的 S_ZERO 快路径）
        for (int k = 0; k < EPB; k++)
          rd_data[k*32 +: 32] <= 32'h0000_0100 * (q_bp[q_rp] + 1);
        q_rem[q_rp] = q_rem[q_rp] - 1;
        if (q_rem[q_rp] == 0) begin
          q_rp  <= (q_rp + 1) % QD;
          q_cnt <= q_cnt - 1;
        end
      end else begin
        rd_valid <= 1'b0;
        rd_last  <= 1'b0;
      end

      if (rd_valid) rx_beats <= rx_beats + 1;
    end
  end

  // ---------------------------------------------------------------- 主流程
  int total_beats;
  int timeout_cyc;
  logic finished;

  initial begin
    if (!$value$plusargs("ACK_LAT=%d", ack_lat)) ack_lat = 0;
    reset_n      = 1'b0;
    start        = 1'b0;
    scratch_base = 64'h0800_0000;
    out_addr     = 64'h0700_0000;
    elem_count   = 32'd512;              // 512/8 = 64 拍 = 2 笔 32 拍请求
    legacy_round = 1'b0;
    total_beats  = 512 / EPB;
    finished     = 1'b0;

    repeat (5) @(posedge clk);
    reset_n <= 1'b1;
    repeat (2) @(posedge clk);
    start <= 1'b1;
    @(posedge clk);
    start <= 1'b0;

    fork
      begin : wait_done
        wait (done === 1'b1);
        @(posedge clk);
        finished = 1'b1;
      end
      begin : timeout
        repeat (40000) @(posedge clk);
      end
    join_any
    disable fork;

    $display("------------------------------------------------------------");
    $display("[tb] ACK_LAT=%0d  total_beats=%0d", ack_lat, total_beats);
    $display("[tb] issued=%0d  received=%0d  dut.rd_cnt=%0d  dut.iss_cnt=%0d",
             got_beats, rx_beats, u_dut.rd_cnt, u_dut.iss_cnt);
    $display("[tb] abs.state=%0d rq_out=%0d req_hold=%0d hit(req&valid)=%0d",
             u_dut.state, u_dut.rq_out, u_dut.req_hold, hit_cnt);
    // 两遍各 total_beats 拍（第 1 遍扫描 + 第 2 遍量化）
    if (finished && (u_dut.rd_cnt == 32'(total_beats)) && (got_beats == 2 * total_beats))
      $display("[tb] RESULT = PASS");
    else
      $display("[tb] RESULT = FAIL  (done=%0d rd_cnt=%0d/%0d got=%0d want=%0d)",
               done, u_dut.rd_cnt, total_beats, got_beats, 2 * total_beats);
    $display("------------------------------------------------------------");
    $finish;
  end

  // 「请求电平为高 & 数据正在回」的重叠拍数 —— 就是电平被提前清掉的窗口
  int hit_cnt;
  always @(posedge clk) begin
    if (!reset_n) hit_cnt <= 0;
    else if (rd_valid && rd_req) hit_cnt <= hit_cnt + 1;
  end

  // ---------------------------------------------------------------- 事件跟踪
  logic rd_req_d;
  always @(posedge clk) begin
    if (!reset_n) rd_req_d <= 1'b0;
    else begin
      rd_req_d <= rd_req;
      if (rd_req !== rd_req_d)
        $display("[mon] t=%0t rd_req %0b->%0b  state=%0d rq_out=%0d iss=%0d rd_cnt=%0d qcnt=%0d",
                 $time, rd_req_d, rd_req, u_dut.state, u_dut.rq_out, u_dut.iss_cnt, u_dut.rd_cnt, q_cnt);
      if (rd_ack)
        $display("[mon] t=%0t ACK  rd_beats=%0d  (mock push)", $time, rd_beats);
      if (u_dut.state == 3'd3 && u_dut.req_hold && !rd_req)
        $display("[mon] t=%0t ??? req_hold=1 但 rd_req=0", $time);
    end
  end

endmodule
