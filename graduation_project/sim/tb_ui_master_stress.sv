// ============================================================================
// tb_ui_master_stress —— mig_ui_master 的压力测试
//
//   与 selfcheck 的区别（这是"压力"而非"功能点"）：
//     · 随机地址（32B 对齐）/ 随机拍数（1~16）/ 随机字节使能（含全 0、半掩、随机）
//     · 模型侧 **随机反压**（+UI_BP=<pct>，pct% 概率拉低 app_rdy 与 app_wdf_rdy）
//     · 先用 shadow 存储器做参考模型，写完再读回**逐字节**比对
//     · 统计吞吐（每拍周期数）与最长停顿，作为性能基线
//
//   plusargs：
//     +OPS=<n>        随机操作数（默认 40）
//     +SEED=<n>       随机种子（默认 1）
//     +UI_BP=<pct>    反压概率（默认 30）
//     +UI_R_LAT=<n>   读延迟（默认 20）
//     +UI_R_GAP=<n>   读拍间空拍（默认 0）
//     +UI_CALIB=<n>   校准拍数（默认 32）
//     +QUIET          只打印结论
//
//   判据：所有读回字节与 shadow 一致 + 无看门狗触发 ⇒ [us2] ALL PASS
// ============================================================================
`timescale 1ns/1ps

module tb_ui_master_stress;
  localparam int BEAT_B = 32;
  localparam int DATA_W = 256;
  localparam int MEM_B  = 16384;      // 16 KB
  localparam int NLINE  = MEM_B / 512;

  logic clk = 1'b0, reset_n = 1'b0, ui_rst = 1'b1;
  always #5 clk = ~clk;

  // ---------------- 引擎 <-> 模型
  logic        rd_req = 1'b0, rd_ack, rd_valid, rd_last, rd_ready = 1'b1;
  logic [63:0] rd_addr = '0;
  logic [7:0]  rd_beats = 8'd0;
  logic [DATA_W-1:0] rd_data;
  logic        wr_req = 1'b0, wr_ack, wr_valid = 1'b0, wr_last = 1'b0, wr_ready, wr_commit;
  logic [63:0] wr_addr = '0;
  logic [7:0]  wr_beats = 8'd0;
  logic [DATA_W-1:0] wr_data = '0;
  logic [BEAT_B-1:0] wr_strb = '0;

  logic [28:0]        app_addr;
  logic [2:0]         app_cmd;
  logic               app_en, app_rdy;
  logic [511:0]       app_wdf_data, app_rd_data;
  logic               app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic [63:0]        app_wdf_mask;
  logic               app_rd_data_valid, app_rd_data_end;
  logic               init_calib_complete;

  mig_ui_master #(.ADDR_W(64), .BEAT_B(BEAT_B), .UI_DW(256), .UI_AW(29)) u_eng (
    .clk(clk), .reset_n(init_calib_complete && !ui_rst),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_beats(rd_beats), .rd_ack(rd_ack),
    .rd_valid(rd_valid), .rd_data(rd_data), .rd_last(rd_last), .rd_ready(rd_ready),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_beats(wr_beats), .wr_ack(wr_ack),
    .wr_valid(wr_valid), .wr_data(wr_data), .wr_strb(wr_strb), .wr_last(wr_last),
    .wr_ready(wr_ready), .wr_commit(wr_commit),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid), .init_calib_complete(init_calib_complete)
  );

  ui_slv_ddr #(.UI_DW(256), .ADDR_W(29), .MEM_KB(16)) u_mem (
    .ui_clk(clk), .ui_rst(ui_rst),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_data_valid),
    .app_rd_data_end(app_rd_data_end),
    .init_calib_complete(init_calib_complete)
  );

  // ---------------- 参考模型（shadow 存储器）
  logic [7:0] shadow [0:MEM_B-1];

  function automatic logic [DATA_W-1:0] pat(input longint unsigned a);
    logic [DATA_W-1:0] d;
    for (int b = 0; b < BEAT_B; b++) d[b*8 +: 8] = 8'(((a + longint'(b)) * 31 + 7) & 8'hFF);
    return d;
  endfunction

  // 拍/字节计数 + 最长停顿统计
  longint cyc = 0, stall_max = 0, stall_cur = 0, beats_wr = 0, beats_rd = 0;
  always @(posedge clk) begin
    cyc <= cyc + 1;
    if ((wr_valid && wr_ready) || (rd_valid && rd_ready)) stall_cur <= 0;
    else begin
      stall_cur <= stall_cur + 1;
      if (stall_cur > stall_max) stall_max <= stall_cur;
    end
  end

  int pass = 0, fail = 0;
  task automatic chk(input bit ok, input string m);
    if (ok) begin pass++; $display("[us2] PASS %s", m); end
    else    begin fail++; $display("[us2] FAIL %s", m); end
  endtask

  // 粘滞握手（ack/commit 是单拍脉冲；只由 always 驱动，避免与 task 竞争）
  int wr_ack_cnt = 0, rd_ack_cnt = 0, wr_cmt_cnt = 0;
  always @(posedge clk) begin
    if (wr_ack)    wr_ack_cnt  <= wr_ack_cnt + 1;
    if (rd_ack)    rd_ack_cnt  <= rd_ack_cnt + 1;
    if (wr_commit) wr_cmt_cnt  <= wr_cmt_cnt + 1;
  end

  // TB 侧看到的读数据拍数（与模型 n_rd_beat、引擎 w_rem 三方对照）
  int valid_cnt = 0, valid_at_eng = 0, rd_ops = 0;
  always @(posedge clk) if (u_mem.app_rd_data_valid) valid_cnt <= valid_cnt + 1;
  // ★同一个时钟沿看**引擎端口**上的 valid：若这里为 0 而 u_mem 侧非 0 ⇒ 连线/多驱动问题
  always @(posedge clk) if (u_eng.app_rd_data_valid) valid_at_eng <= valid_at_eng + 1;

  // ★引擎进入 R_GET 的次数 = 引擎认为"读命令已被受理"的次数
  //   与模型 n_cmd_rd 比对：若 engine 多于 model ⇒ 有命令引擎认定受理、模型却没登记
  int eng_rget = 0;
  logic [2:0] rs_q = 3'd0;
  always @(posedge clk) begin
    rs_q <= u_eng.rs;
    // 只统计 R_CMD(1) -> R_GET(2)：这才是"引擎认定读命令被受理"的次数
    // （R_OUT->R_GET 是取下一个 UI 字，不能算命令）
    if (u_eng.rs == 3'd2 && rs_q == 3'd1) eng_rget <= eng_rget + 1;
  end

  // ★同步断言：valid 到达的那一拍，引擎内部的 w_rem 是否真的会+1
  //   （若 rs=R_ID 而同拍有 valid，说明这是"上一笔的尾巴"，会被 R_ID 的 w_rem<=0 覆盖）
  int drop_rid = 0, drop_other = 0;
  always @(posedge clk) begin
    if (u_eng.app_rd_data_valid) begin
      if (u_eng.rs == 3'd0) drop_rid <= drop_rid + 1;      // 落在 R_ID：被清零覆盖
      else if (u_eng.w_rem == 4'd8) drop_other <= drop_other + 1; // 缓冲满：丢失
    end
  end

  // ---------------- 写 N 拍（带 mask），同时更新 shadow
  task automatic wr(input longint unsigned a, input int beats, input logic [BEAT_B-1:0] strb);
    longint unsigned aa;
    begin : wr_task
      int a0 = wr_ack_cnt, c0 = wr_cmt_cnt;
      wr_addr  = a;
      wr_beats = 8'(beats - 1);
      wr_req   = 1'b1;
      @(posedge clk);
      while (wr_ack_cnt == a0) @(posedge clk);
      wr_req = 1'b0;
      for (int i = 0; i < beats; i++) begin
        aa = a + longint'(i * BEAT_B);
        wr_data = pat(aa);
        wr_strb = strb;
        wr_last = (i == beats-1);
        wr_valid = 1'b1;
        @(posedge clk);
        begin : beat_wait
          int wcnt_to = 0;
          while (!wr_ready) begin
            @(posedge clk);
            wcnt_to++;
            if (wcnt_to == 2000) begin
              $display("[us2] BEAT-STALL i=%0d/%0d base=%0h ws=%0d wcnt=%0d widx=%0d wbase=%0d wrem=%0d wuii=%0d app_en=%b app_rdy=%b",
                       i, beats, a, u_eng.ws, u_eng.w_rem, u_eng.w_rem, u_eng.w_addr,
                       u_eng.w_rem, u_eng.w_rem, app_en, app_rdy);
              $finish;
            end
          end
        end
        wr_valid = 1'b0;
        beats_wr <= beats_wr + 1;
        // shadow 同步：只有 strb=1 的字节被写
        for (int b = 0; b < BEAT_B; b++)
          if (strb[b]) shadow[aa + longint'(b)] <= pat(aa)[b*8 +: 8];
      end
      wr_last = 1'b0;
      begin : cmt_wait
        int to = 0;
        while (wr_cmt_cnt == c0) begin
          @(posedge clk);
          to++;
          if (to == 20000) begin
            $display("[us2] CMT-TIMEOUT a=%0h beats=%0d | ws=%0d wcnt=%0d wuii=%0d wrem=%0d c0=%0d cmt=%0d | app_en=%b app_rdy=%b wdf_wren=%b wdf_rdy=%b wdf_end=%b",
                     a, beats, u_eng.ws, u_eng.w_rem, u_eng.w_rem, u_eng.w_rem, c0, wr_cmt_cnt,
                     app_en, app_rdy, app_wdf_wren, app_wdf_rdy, app_wdf_end);
            $display("[us2]   模型: cmd_wr=%0d wdf_beat=%0d wdf_end_cnt=%0d wr_open=%b wbuf_cnt=%0d err_pair=%0d",
                     u_mem.n_cmd_wr, u_mem.n_wdf_beat, u_mem.n_wdf_end,
                     u_mem.wr_open, u_mem.wbuf_cnt, u_mem.err_pair);
            $fflush();
            $finish;
          end
        end
      end
      $display("[us2] op wr OK a=%0h beats=%0d cmt=%0d", a, beats, wr_cmt_cnt); $fflush();
    end
  endtask

  // ---------------- 读 N 拍并逐字节比对
  task automatic rd_chk(input longint unsigned a, input int beats, inout int bad);
    longint unsigned aa;
    logic [DATA_W-1:0] exp;
    begin : rd_task
      int a0 = rd_ack_cnt;
      rd_ops = rd_ops + 1;          // 本 TB 发起的读事务数（与模型 n_cmd_rd 逐笔比对）
      rd_addr  = a;
      rd_beats = 8'(beats - 1);
      rd_req   = 1'b1;
      @(posedge clk);
      while (rd_ack_cnt == a0) @(posedge clk);
      rd_req = 1'b0;
      rd_ready = 1'b1;
      for (int i = 0; i < beats; i++) begin
        aa = a + longint'(i * BEAT_B);
        exp = pat(aa);
        @(posedge clk);
        while (!rd_valid) @(posedge clk);
        beats_rd <= beats_rd + 1;
        for (int b = 0; b < BEAT_B; b++)
          if (rd_data[b*8 +: 8] !== shadow[aa + longint'(b)]) begin
            bad++;
            if (bad <= 3)
              $display("[us2]   MISMATCH @%0d byte%0d got=%02h exp=%02h", aa, b,
                       rd_data[b*8 +: 8], shadow[aa + longint'(b)]);
          end
      end
      rd_ready = 1'b0;
    end
  endtask

  // ---------------- 主流程
  int ops = 40, seed = 1, bad_tot = 0;
  // 随机操作参数（模块级，避免 static 块内声明问题）
  int unsigned        beat_off, nbeat, nb;
  longint unsigned    line, base, maxb;
  logic [BEAT_B-1:0]  strb;
  int                 bad;

  initial begin
    if (!$value$plusargs("OPS=%d", ops))  ops  = 40;
    if (!$value$plusargs("SEED=%d", seed)) seed = 1;
    void'($urandom(seed));
    for (int i = 0; i < MEM_B; i++) shadow[i] = 8'hA5;
    // ★把模型存储也预置成 0xA5：否则"未写字节"读回是模型初值(0)，与 shadow 的 0xA5 不符 ⇒
    //   会产生大量假 MISMATCH（这是压力测试第一轮暴露的 TB 侧问题，不是 RTL 缺陷）。
    for (int i = 0; i < (MEM_B/32); i++) u_mem.mem[i] = {32{8'hA5}};   // 32B/UI 字

    ui_rst = 1'b1;
    repeat (10) @(posedge clk);
    ui_rst = 1'b0;
    while (init_calib_complete !== 1'b1) @(posedge clk);
    repeat (20) @(posedge clk);

    $display("[us2] 开始压力测试: ops=%0d seed=%0d", ops, seed);

    for (int k = 0; k < ops; k++) begin
      beat_off = $urandom % 16;                          // 行内起始拍（0..15）
      nbeat    = 1 + ($urandom % 16);                    // 1..16 拍
      line     = longint'($urandom % (MEM_B/512)) * 512;
      base     = line + longint'(beat_off * 32);
      maxb     = 4096 - base % 4096;                     // 不跨 4KB
      nb       = nbeat;
      bad      = 0;
      if (longint'(nb * 32) > maxb) nb = int'(maxb / 32);
      if (nb == 0) nb = 1;

      case ($urandom % 5)
        0: strb = {BEAT_B{1'b1}};
        1: strb = {{(BEAT_B/2){1'b0}}, {(BEAT_B/2){1'b1}}};
        2: strb = {{(BEAT_B/2){1'b1}}, {(BEAT_B/2){1'b0}}};
        3: strb = '0;                                     // 全 0：不应写入任何字节
        default: begin
          for (int b = 0; b < BEAT_B; b++) strb[b] = $urandom;
        end
      endcase

      wr(base, nb, strb);
      rd_chk(base, nb, bad);
      if (bad != 0) begin
        bad_tot += bad;
        $display("[us2] op#%0d base=%0h beats=%0d strb=%h => %0d 字节不符", k, base, nb, strb, bad);
      end
    end

    $display("[us2] 压力完成: 写 %0d 拍 / 读 %0d 拍 / 周期 %0d / 最长停顿 %0d 拍",
             beats_wr, beats_rd, cyc, stall_max);
    $display("[us2] 吞吐: %0.3f 拍/周期（理想 0.5 即每拍双沿忙）", real'(beats_wr + beats_rd) / real'(cyc));
    chk(bad_tot == 0, $sformatf("随机 %0d 组操作逐字节一致（错 %0d）", ops, bad_tot));
    $display("[us2] SUMMARY pass=%0d fail=%0d", pass, fail);
    if (fail == 0) $display("[us2] ALL PASS"); else $display("[us2] FAIL");
    $finish;
  end

  // 全局看门狗：防止无限等待
  // ★注意：反压(UI_BP)越高，同一组操作耗的周期数成倍增加。20 ms 仿真时间在 BP=30/20 组时会
  //   先到期（模型侧计数其实完全配平、无错），会把"跑得慢"误判成"挂死"。
  initial begin
    #400_000_000;
    $display("[us2] GLOBAL TIMEOUT: req=%b ack=%b wr_valid=%b wr_ready=%b rd_valid=%b | ws=%0d wcnt=%0d widx=%0d wuii=%0d wbase=%0d wrem=%0d",
             wr_req, wr_ack, wr_valid, wr_ready, rd_valid,
             u_eng.ws, u_eng.w_rem, u_eng.w_rem, u_eng.w_rem, u_eng.w_addr, u_eng.w_rem);
    // ★读侧全量状态：引擎 rs/r_rem/r_rem/r_rem + 模型 rd_go/rbusy/rd_cnt + 握手电平
    $display("[us2]   RD: rs=%0d r_rem=%0d r_rem=%0d r_rem=%0d | rd_req=%b rd_ack=%b rd_ready=%b rd_valid=%b",
             u_eng.rs, u_eng.r_rem, u_eng.r_rem, u_eng.r_rem,
             rd_req, rd_ack, rd_ready, rd_valid);
    $display("[us2]   模型读: rd_go=%b rbusy=%b rd_cnt=%0d rd_wait=%0d | app_en=%b app_rdy=%b app_cmd=%0d",
             u_mem.rd_go, u_mem.rbusy, u_mem.rd_cnt, u_mem.rd_wait,
             app_en, app_rdy, app_cmd);
    // ★分工判定：模型发了多少拍(rd_beat) vs TB 看到多少拍(valid_cnt) vs 引擎收字(w_rem)
    $display("[us2]   拍数: model_rd_beat=%0d tb_valid_cnt=%0d valid_at_eng=%0d engine_wf_cnt=%0d engine_r_wcnt=%0d",
             u_mem.n_rd_beat, valid_cnt, valid_at_eng, u_eng.w_rem, u_eng.r_rem);
    $display("[us2]   丢失分类: valid落在R_ID(被清零覆盖)=%0d 缓冲满(>=8)=%0d", drop_rid, drop_other);
    // ★逐笔计数比对：TB 发起读事务数 vs 引擎 ack 数 vs 模型登记的读命令数
    //   若 tb_ops > model_cmd_rd ⇒ 有读命令在模型侧**未被登记**（双方对"受理"判定不一致）
    $display("[us2]   读事务配平: tb_ops=%0d engine_ack=%0d model_cmd_rd=%0d  (差: %0d / %0d)",
             rd_ops, rd_ack_cnt, u_mem.n_cmd_rd,
             rd_ops - int'(u_mem.n_cmd_rd), rd_ack_cnt - int'(u_mem.n_cmd_rd));
    $display("[us2]   ★命令配平: engine进入R_GET=%0d  model登记读命令=%0d  => 丢失=%0d",
             eng_rget, u_mem.n_cmd_rd, eng_rget - int'(u_mem.n_cmd_rd));
    $display("[us2]   app_en=%b app_rdy=%b wdf_wren=%b wdf_rdy=%b wdf_end=%b",
             app_en, app_rdy, app_wdf_wren, app_wdf_rdy, app_wdf_end);
    $display("[us2]   读侧: rs=%0d rd_ready=%b r_rem=%0d r_rem=%0d r_rem=%0d",
             u_eng.rs, rd_ready, u_eng.r_rem, u_eng.r_rem, u_eng.r_rem);
    // 模型侧计数：判定"命令是否被接收 / 数据是否收满 / 是否超时丢弃"
    $display("[us2]   模型: cmd_wr=%0d wdf_beat=%0d wdf_end=%0d wr_open=%b wbuf_cnt=%0d err_pair=%0d cmd_rej=%0d",
             u_mem.n_cmd_wr, u_mem.n_wdf_beat, u_mem.n_wdf_end,
             u_mem.wr_open, u_mem.wbuf_cnt, u_mem.err_pair, u_mem.n_cmd_rej_backpressure);
    $display("[us2] SUMMARY pass=%0d fail=%0d (TIMEOUT)", pass, fail);
    $finish;
  end
endmodule
