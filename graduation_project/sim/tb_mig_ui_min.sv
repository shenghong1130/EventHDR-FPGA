// =============================================================================
//  tb_mig_ui_min.sv —— mig_ui_master 最小化隔离 TB（xsim）
//
//  目的：复现真板上 T_SCANQUANT 死锁（STATUS=0x3 恒定，BUSY 不落）。
//
//  主 TB 的 ui_slv_ddr 把 app_rdy 限成"只允许 1 笔读在飞"：
//        assign app_rdy = (!ui_rst && !rbusy && ...) && bp_a;
//  ⇒ mig_ui_master 的"多笔在飞"从未被真正激活。本 TB 用 +MULTI_RD 切换两套模型：
//      MULTI_RD=0  单笔（等价主 TB 现状）
//      MULTI_RD=1  多笔（与真 MIG 一致：命令队列 RDQ_D，队列未满 app_rdy=1，
//                  数据严格 in-order 返回，读数据无 ready 反压）
//
//  判据：全部请求在超时内完成，接收拍数 == 发送拍数，DUT 无残留。
//
//  运行（msim/ 下）：
//    xvlog -sv ../rtl/rtl/mig_ui_master.sv ../rtl/tb/tb_mig_ui_min.sv
//    xelab -debug typical tb_mig_ui_min -s tb_min
//    xsim tb_min -R -testplusarg MULTI_RD=1
// =============================================================================

`timescale 1ns / 1ps

module tb_mig_ui_min;

  localparam int BEAT_B = 32;
  localparam int UI_DW  = 256;
  localparam int UI_AW  = 29;
  localparam int ADDR_W = 64;
  localparam int RDQ_D  = 8;
  localparam int MEM_W  = 1 << 16;   // 65536 UI 字 = 2 MB
  localparam int R_LAT  = 20;

  // ---------------------------------------------------------------- plusargs
  int multi_rd   = 0;
  int n_req      = 400;
  int beats_per  = 64;

  logic clk     = 1'b0;
  logic reset_n = 1'b0;
  logic rst_done = 1'b0;

  always #5 clk = ~clk;

  initial begin
    void'($value$plusargs("MULTI_RD=%d", multi_rd));
    void'($value$plusargs("NREQ=%d",     n_req));
    void'($value$plusargs("BEATS=%d",    beats_per));
    $display("[min] cfg: MULTI_RD=%0d NREQ=%0d BEATS=%0d", multi_rd, n_req, beats_per);
    repeat (10) @(posedge clk);
    reset_n  <= 1'b1;
    rst_done <= 1'b1;
  end

  // ---------------------------------------------------------------- DUT 前端
  logic                rd_req   = 1'b0;
  logic [ADDR_W-1:0]   rd_addr  = '0;
  logic [7:0]          rd_beats = '0;
  logic                rd_ack, rd_valid, rd_last;
  logic [BEAT_B*8-1:0] rd_data;

  // ★前端反压（关键）：真板上 absmax_quant 在写 event_int8 时会暂停取数，
  //   使 mig_ui_master 的输出 FIFO 满 ⇒ 读机停发命令。
  //   若 of_cnt/r_pend 计数在"反压 + 多笔在飞"组合下出错，就会永久认为 FIFO 满 ⇒ 死锁。
  //   RDY=0 恒取（前面已验证 PASS）；RDY=1 50% 占空；RDY=2 长阻塞（每 200 拍停 150 拍）
  int  rdy_mode = 0;
  int  rdy_cnt  = 0;
  logic rd_ready = 1'b1;
  initial void'($value$plusargs("RDY=%d", rdy_mode));
  always @(posedge clk) begin
    if (!reset_n) begin
      rdy_cnt  <= 0;
      rd_ready <= 1'b0;
    end else begin
      rdy_cnt <= rdy_cnt + 1;
      case (rdy_mode)
        1:       rd_ready <= rdy_cnt[3];                       // 50% 占空
        2:       rd_ready <= ((rdy_cnt % 200) < 50);           // 长阻塞：25% 占空
        default: rd_ready <= 1'b1;
      endcase
    end
  end

  logic                wr_req = 1'b0, wr_valid = 1'b0, wr_last = 1'b0;
  logic [ADDR_W-1:0]   wr_addr = '0;
  logic [7:0]          wr_beats = '0;
  logic [BEAT_B*8-1:0] wr_data = '0;
  logic [BEAT_B-1:0]   wr_strb = '1;
  logic                wr_ack, wr_ready, wr_commit;

  // ---------------------------------------------------------------- MIG UI
  logic [UI_AW-1:0]    app_addr;
  logic [2:0]          app_cmd;
  logic                app_en;
  logic                app_rdy;
  logic [UI_DW-1:0]    app_wdf_data;
  logic                app_wdf_wren, app_wdf_end;
  logic [UI_DW/8-1:0]  app_wdf_mask;
  logic                app_wdf_rdy;
  logic [UI_DW-1:0]    app_rd_data;
  logic                app_rd_data_end, app_rd_data_valid;
  logic                init_calib_complete;

  mig_ui_master #(
    .ADDR_W (ADDR_W),
    .BEAT_B (BEAT_B),
    .UI_DW  (UI_DW),
    .UI_AW  (UI_AW)
  ) dut (
    .clk(clk), .reset_n(reset_n),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_beats(rd_beats), .rd_ack(rd_ack),
    .rd_valid(rd_valid), .rd_data(rd_data), .rd_last(rd_last), .rd_ready(rd_ready),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_beats(wr_beats), .wr_ack(wr_ack),
    .wr_valid(wr_valid), .wr_data(wr_data), .wr_strb(wr_strb), .wr_last(wr_last),
    .wr_ready(wr_ready), .wr_commit(wr_commit),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid),
    .init_calib_complete(init_calib_complete)
  );

  // ===========================================================================
  //  PL DDR 行为模型（读侧）
  // ===========================================================================
  logic [UI_DW-1:0] mem [0:MEM_W-1];
  initial begin
    for (int i = 0; i < MEM_W; i++) mem[i] = UI_DW'(i);
  end

  assign init_calib_complete = rst_done;
  assign app_wdf_rdy         = rst_done;

  logic [UI_AW-1:0] rq_addr [0:RDQ_D-1];
  logic [31:0]      rq_due  [0:RDQ_D-1];
  logic             rq_v    [0:RDQ_D-1];
  logic [2:0]       rq_wp = '0, rq_rp = '0;
  logic [3:0]       rq_cnt = '0;
  logic [31:0]      tick   = '0;
  logic             rbusy  = 1'b0;

  wire cmd_hs    = app_en && app_rdy;
  wire cmd_is_rd = (app_cmd == 3'd1);

  assign app_rdy = rst_done && (
      (multi_rd == 0) ? (!rbusy && (app_cmd == 3'd1))
                      : (rq_cnt < 4'(RDQ_D))
  );

  wire rd_pop = (multi_rd == 0)
              ? (rbusy && (tick >= rq_due[rq_rp]))
              : (rq_v[rq_rp] && (tick >= rq_due[rq_rp]));

  int unsigned rx_beats = 0;

  always @(posedge clk) begin
    if (!reset_n) begin
      tick              <= '0;
      rq_wp             <= '0;
      rq_rp             <= '0;
      rq_cnt            <= '0;
      rbusy             <= 1'b0;
      app_rd_data       <= '0;
      app_rd_data_valid <= 1'b0;
      app_rd_data_end   <= 1'b0;
      rx_beats          <= 0;
      for (int i = 0; i < RDQ_D; i++) begin
        rq_v[i]    <= 1'b0;
        rq_addr[i] <= '0;
        rq_due[i]  <= '0;
      end
    end else begin
      tick              <= tick + 32'd1;
      app_rd_data_valid <= 1'b0;
      app_rd_data_end   <= 1'b0;

      if (cmd_hs && cmd_is_rd) begin
        rq_addr[rq_wp] <= app_addr;
        rq_v   [rq_wp] <= 1'b1;
        rq_due [rq_wp] <= tick + 32'(R_LAT);
        rq_wp          <= rq_wp + 3'd1;
        if (multi_rd == 0) rbusy <= 1'b1;
      end

      if (rd_pop) begin
        app_rd_data       <= mem[int'(rq_addr[rq_rp]) % MEM_W];
        app_rd_data_valid <= 1'b1;
        app_rd_data_end   <= 1'b1;
        rq_v  [rq_rp]     <= 1'b0;
        rq_rp             <= rq_rp + 3'd1;
        rx_beats          <= rx_beats + 1;
        if (multi_rd == 0) rbusy <= 1'b0;
      end

      rq_cnt <= rq_cnt + ((cmd_hs && cmd_is_rd) ? 4'd1 : 4'd0) - (rd_pop ? 4'd1 : 4'd0);
    end
  end

  // ===========================================================================
  //  激励：连续发 n_req 笔读
  // ===========================================================================
  int unsigned tx_beats = 0;
  int unsigned issued   = 0;
  logic        ack_to   = 1'b0;
  logic        rx_to    = 1'b0;

  // ack 看门狗
  logic ack_seen = 1'b0;
  int   ack_wait = 0;
  always @(posedge clk) begin
    if (rd_req && !rd_ack) ack_wait <= ack_wait + 1;
    else                   ack_wait <= 0;
    if (ack_wait > 200000) ack_to <= 1'b1;
    if (rd_ack) ack_seen <= 1'b1;
  end

  initial begin
    wait (rst_done);
    repeat (5) @(posedge clk);

    for (int r = 0; r < n_req; r++) begin
      @(posedge clk);
      rd_req   <= 1'b1;
      rd_addr  <= ADDR_W'(r * beats_per * BEAT_B);
      rd_beats <= 8'(beats_per - 1);
      ack_seen <= 1'b0;
      @(posedge clk);
      while (!ack_seen) begin
        @(posedge clk);
        if (ack_to) begin
          $display("[min] FAIL(ack): 第 %0d 笔 200000 拍没等到 rd_ack", r);
          $display("[min] DUT: r_act=%b r_todo=%0d r_rem=%0d r_pend=%0d of_cnt=%0d",
                   dut.r_act, dut.r_todo, dut.r_rem, dut.r_pend, dut.of_cnt);
          $fatal(1);
        end
      end
      rd_req  <= 1'b0;
      issued   = issued + 1;
      tx_beats = tx_beats + beats_per;
      @(posedge clk);
    end

    $display("[min] 已发 %0d 笔 / %0d 拍", issued, tx_beats);

    // 等接收配平
    ack_wait = 0;
    while (rx_beats < tx_beats) begin
      @(posedge clk);
      ack_wait = ack_wait + 1;
      if (ack_wait > 500000) begin
        $display("[min] FAIL(rx): 500000 拍内只收到 %0d / %0d 拍", rx_beats, tx_beats);
        $display("[min] DUT: r_act=%b r_todo=%0d r_rem=%0d r_pend=%0d of_cnt=%0d of_wp=%0d of_rp=%0d r_addr=%h",
                 dut.r_act, dut.r_todo, dut.r_rem, dut.r_pend, dut.of_cnt,
                 dut.of_wp, dut.of_rp, dut.r_addr);
        $display("[min] MODEL: rq_cnt=%0d rq_wp=%0d rq_rp=%0d busy=%b",
                 rq_cnt, rq_wp, rq_rp, rbusy);
        $fatal(1);
      end
    end

    repeat (30) @(posedge clk);
    $display("[min] ===== SUMMARY =====");
    $display("[min] MULTI_RD = %0d", multi_rd);
    $display("[min] 笔数 %0d / 发 %0d 拍 / 收 %0d 拍", issued, tx_beats, rx_beats);
    $display("[min] DUT 残留: r_act=%b r_todo=%0d r_rem=%0d r_pend=%0d of_cnt=%0d",
             dut.r_act, dut.r_todo, dut.r_rem, dut.r_pend, dut.of_cnt);
    if ((rx_beats == tx_beats) && !dut.r_act && (dut.r_pend == 0) && (dut.of_cnt == 0)) begin
      $display("[min] PASS");
    end else begin
      $display("[min] FAIL");
      $fatal(1);
    end
    $finish;
  end

  initial begin
    repeat (20000000) @(posedge clk);
    $display("[min] GLOBAL TIMEOUT rx=%0d tx=%0d", rx_beats, tx_beats);
    $fatal(1);
  end

endmodule
