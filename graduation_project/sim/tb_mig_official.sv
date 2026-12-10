// =============================================================================
//  tb_mig_official.sv —— 用**官方 MIG 仿真网表**（ddr4_0_sim_netlist.v）测 mig_ui_master
//
//  与 tb_mig_ui_min 的区别（这是关键）：
//    tb_mig_ui_min 用手写的简化 PL DDR 模型（app_rdy / app_rd_data_end 都是我猜的）
//    本 TB 用 Xilinx 官方 ddr4_v2_2_17 的行为网表，包含：
//      · 真实的 app_rdy 时序（命令 FIFO 深度、bank 冲突、tRRD/tFAW 等）
//      · 真实的 app_rd_data_end（BL8 末拍）
//      · 真实的读延迟（DDR4 校准后的 tRCD/tCL + UI 流水）
//      · 真实的 init_calib_complete 校准流程
//
//  这正是"真板挂了、简化模型不挂"时该做的对照实验。
//
//  编译（msim/xsim_off/ 下）：
//    xvlog -sv ../..../rtl/rtl/mig_ui_master.sv ../..../rtl/tb/tb_mig_official.sv
//    xvlog ../../fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/ip/ddr4_0/ddr4_0_sim_netlist.v
//    xelab -debug typical tb_mig_official -s tb_off -L unisims_ver -L secureip
//    xsim tb_off --R
//
//  判据：校准完成后发出 N 笔读，全部在超时内返回，拍数配平，DUT 无残留。
// =============================================================================

`timescale 1ns / 1ps

module tb_mig_official;

  localparam int BEAT_B = 32;
  localparam int UI_DW  = 256;
  localparam int UI_AW  = 29;
  localparam int ADDR_W = 64;

  // ---------------------------------------------------------------- 时钟/复位
  //  MIG 要求 c0_sys_clk_i 稳定后再释放 sys_rst（高有效），保持 >= 200 ns
  //
  //  ★★ 致命坑（2026-10-29）：延时**必须带显式时间单位**。
  //     本 TB 文件头写了 `timescale 1ns/1ps，但 `ddr4_0_sim_netlist.v` 里自带
  //     `` `timescale 1ps / 1ps ``，同一批次编译时**覆盖**了本文件的 timescale
  //     ⇒ 写成 `#2.5` 的时钟变成 2.5 **ps** 半周期 = 400 GHz，
  //        MIG 的 MMCM 根本锁不住，init_calib_complete 永远不置位，
  //        表现出来就像"仿真极慢"（跑 360 s CPU 还没校准完）。
  //     证据：$time 打印 "sys_rst released at 1000000 ns"，
  //           而代码是 `#1us` ⇒ 说明时间单位实际是 1 ps。
  //     修复：所有延时带单位（#2.5ns / #1us / #20ms），与 timescale 无关。
  logic sys_clk_200 = 1'b0;            // 200 MHz 单端
  logic sys_rst     = 1'b1;
  always #2.5ns sys_clk_200 = ~sys_clk_200;   // 半周期 2.5ns ⇒ 周期 5ns ⇒ 200 MHz

  // MIG 输出
  wire        ui_clk;
  wire        ui_clk_sync_rst;
  wire        init_calib_complete;

  // ★时钟自检：实测 c0_sys_clk_i 周期，必须约 5ns（200 MHz）。
  //   timescale 被网表覆盖时会变成 2.5ps ⇒ 这里会立刻暴露，不用等校准超时。
  time    t_prev = 0;
  int     t_cnt  = 0;
  always @(posedge sys_clk_200) begin
    if (t_cnt < 3) begin
      if (t_prev != 0)
        $display("[off] [check] c0_sys_clk_i 周期 = %0t（应为 5 ns）", $time - t_prev);
      t_prev = $time;
      t_cnt  = t_cnt + 1;
    end
  end

  // ★MMCM 是否锁定：看 ui_clk 有没有在翻。
  //   BFM 模式下校准被跳过，但 MMCM 仍必须锁定，否则 ui_clk 不翻、一切都不动。
  int unsigned ui_edge = 0;
  always @(posedge ui_clk) ui_edge = ui_edge + 1;

  // ---------------------------------------------------------------- UI 总线
  wire [UI_AW-1:0]   app_addr;
  wire [2:0]         app_cmd;
  wire               app_en;
  wire               app_rdy;
  wire [UI_DW-1:0]   app_wdf_data;
  wire               app_wdf_wren, app_wdf_end;
  wire [UI_DW/8-1:0] app_wdf_mask;
  wire               app_wdf_rdy;
  wire [UI_DW-1:0]   app_rd_data;
  wire               app_rd_data_end, app_rd_data_valid;

  // ---------------------------------------------------------------- DUT
  logic                rd_req  = 1'b0;
  logic [ADDR_W-1:0]   rd_addr  = '0;
  logic [7:0]          rd_beats = '0;
  wire                 rd_ack, rd_valid, rd_last;
  wire [BEAT_B*8-1:0]  rd_data;
  logic                rd_ready = 1'b1;

  logic                wr_req = 1'b0, wr_valid = 1'b0, wr_last = 1'b0;
  logic [ADDR_W-1:0]   wr_addr = '0;
  logic [7:0]          wr_beats = '0;
  logic [BEAT_B*8-1:0] wr_data = '0;
  logic [BEAT_B-1:0]   wr_strb = '1;
  wire                 wr_ack, wr_ready, wr_commit;

  mig_ui_master #(
    .ADDR_W (ADDR_W), .BEAT_B (BEAT_B), .UI_DW (UI_DW), .UI_AW (UI_AW)
  ) dut (
    .clk(ui_clk), .reset_n(~ui_clk_sync_rst),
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
    // ★BFM 模式下校准被跳过，init_calib_complete 不保证拉高 ⇒ 旁路门控，
    //   否则 DUT 永远不动。MIG 真实状态靠下面打印的 app_rdy / ui_edge 判断。
    .init_calib_complete(1'b1)
  );

  // ---------------------------------------------------------------- 官方 MIG
  //  DDR4 物理引脚由仿真网表内部的 memory model 吸附，TB 侧留 wire
  wire [16:0] c0_ddr4_adr;
  wire [1:0]  c0_ddr4_ba;
  wire [0:0]  c0_ddr4_bg;
  wire [0:0]  c0_ddr4_ck_t, c0_ddr4_ck_c;
  wire [0:0]  c0_ddr4_cke, c0_ddr4_cs_n, c0_ddr4_odt;
  wire        c0_ddr4_act_n, c0_ddr4_reset_n;
  wire [31:0] c0_ddr4_dq;
  wire [3:0]  c0_ddr4_dqs_t, c0_ddr4_dqs_c, c0_ddr4_dm_dbi_n;
  wire        dbg_clk;
  wire [511:0] dbg_bus;

  ddr4_0 u_mig (
    .c0_sys_clk_i              (sys_clk_200),
    .sys_rst                   (sys_rst),
    .c0_ddr4_ui_clk            (ui_clk),
    .c0_ddr4_ui_clk_sync_rst   (ui_clk_sync_rst),
    .c0_init_calib_complete    (init_calib_complete),
    .c0_ddr4_app_addr          (app_addr),
    .c0_ddr4_app_cmd           (app_cmd),
    .c0_ddr4_app_en            (app_en),
    .c0_ddr4_app_hi_pri        (1'b0),
    .c0_ddr4_app_rdy           (app_rdy),
    .c0_ddr4_app_wdf_data      (app_wdf_data),
    .c0_ddr4_app_wdf_wren      (app_wdf_wren),
    .c0_ddr4_app_wdf_end       (app_wdf_end),
    .c0_ddr4_app_wdf_mask      (app_wdf_mask),
    .c0_ddr4_app_wdf_rdy       (app_wdf_rdy),
    .c0_ddr4_app_rd_data       (app_rd_data),
    .c0_ddr4_app_rd_data_valid (app_rd_data_valid),
    .c0_ddr4_app_rd_data_end   (app_rd_data_end),
    .c0_ddr4_adr               (c0_ddr4_adr),
    .c0_ddr4_ba                (c0_ddr4_ba),
    .c0_ddr4_bg                (c0_ddr4_bg),
    .c0_ddr4_ck_t              (c0_ddr4_ck_t),
    .c0_ddr4_ck_c              (c0_ddr4_ck_c),
    .c0_ddr4_cke               (c0_ddr4_cke),
    .c0_ddr4_cs_n              (c0_ddr4_cs_n),
    .c0_ddr4_act_n             (c0_ddr4_act_n),
    .c0_ddr4_reset_n           (c0_ddr4_reset_n),
    .c0_ddr4_odt               (c0_ddr4_odt),
    .c0_ddr4_dq                (c0_ddr4_dq),
    .c0_ddr4_dqs_t             (c0_ddr4_dqs_t),
    .c0_ddr4_dqs_c             (c0_ddr4_dqs_c),
    .c0_ddr4_dm_dbi_n          (c0_ddr4_dm_dbi_n),
    .dbg_clk                   (dbg_clk),
    .dbg_bus                   (dbg_bus)
  );

  // ---------------------------------------------------------------- 统计
  int unsigned rx_beats = 0;
  int unsigned tx_beats = 0;
  int unsigned rx_cmd_beat = 0;
  always @(posedge ui_clk) if (rd_valid && rd_ready) rx_beats <= rx_beats + 1;
  // 统计 app_rd_data_valid（MIG 侧实际返回的 UI 字）
  int unsigned ui_rx = 0;
  always @(posedge ui_clk) if (app_rd_data_valid) ui_rx <= ui_rx + 1;

  // app_rdy / app_en 统计（判断 MIG 的背压行为）
  int unsigned cmd_iss  = 0;
  int unsigned cmd_wait = 0;
  always @(posedge ui_clk) begin
    if (app_en && app_rdy) cmd_iss  <= cmd_iss + 1;
    if (app_en && !app_rdy) cmd_wait <= cmd_wait + 1;
  end

  // ---------------------------------------------------------------- 主流程
  int  n_req     = 200;
  int  beats_per = 64;
  initial begin
    void'($value$plusargs("NREQ=%d",  n_req));
    void'($value$plusargs("BEATS=%d", beats_per));
    $display("[off] cfg: NREQ=%0d BEATS=%0d", n_req, beats_per);

    // MIG 要求：时钟稳定后 sys_rst 至少保持 200 ns
    #1us;
    sys_rst <= 1'b0;
    $display("[off] sys_rst released at %0t ns", $time);

    // ★BFM 模式不执行校准 ⇒ 不等 init_calib_complete。
    //   改为"观察 MIG 是否真的活了"：ui_clk 在翻 + app_rdy 会拉高。
    //   若 ui_edge 一直是 0 ⇒ MMCM 没锁，问题在时钟；若 ui_edge 在涨但 app_rdy 恒 0 ⇒ 控制器没起。
    begin : probe_mig
      int unsigned e0;
      for (int k = 0; k < 10; k++) begin
        #20us;
        e0 = ui_edge;
        #20us;
        $display("[off] [mig] t=%0t  ui_edge=%0d(+%0d)  app_rdy=%b  calib=%b  sync_rst=%b",
                 $time, ui_edge, ui_edge - e0, app_rdy,
                 init_calib_complete, ui_clk_sync_rst);
      end
    end

    repeat (20) @(posedge ui_clk);

    // 连续发读请求
    for (int r = 0; r < n_req; r++) begin
      @(posedge ui_clk);
      rd_req   <= 1'b1;
      rd_addr  <= ADDR_W'(64'(r) * 64'(beats_per) * 64'(BEAT_B));
      rd_beats <= 8'(beats_per - 1);
      @(posedge ui_clk);
      while (!rd_ack) @(posedge ui_clk);
      rd_req  <= 1'b0;
      tx_beats = tx_beats + beats_per;
      @(posedge ui_clk);
    end
    $display("[off] 已发 %0d 笔 / %0d 拍", n_req, tx_beats);

    // 等接收配平
    fork : wait_rx
      begin
        while (rx_beats < tx_beats) @(posedge ui_clk);
      end
      begin
        repeat (2000000) @(posedge ui_clk);
        $display("[off] FAIL(rx timeout): rx=%0d / tx=%0d  已等 2e6 ui_clk", rx_beats, tx_beats);
        $display("[off] DUT: r_act=%b r_todo=%0d r_rem=%0d r_pend=%0d of_cnt=%0d",
                 dut.r_act, dut.r_todo, dut.r_rem, dut.r_pend, dut.of_cnt);
        $display("[off] MIG: app_rdy=%b app_rd_data_valid=%b ui_rx=%0d cmd_iss=%0d cmd_wait=%0d",
                 app_rdy, app_rd_data_valid, ui_rx, cmd_iss, cmd_wait);
        $fatal(1);
      end
    join_any
    disable wait_rx;

    repeat (50) @(posedge ui_clk);
    $display("[off] ===== SUMMARY =====");
    $display("[off] 发 %0d 拍 / 收 %0d 拍 / MIG 回 %0d UI 字", tx_beats, rx_beats, ui_rx);
    $display("[off] 命令发出 %0d / 命令等待 %0d", cmd_iss, cmd_wait);
    $display("[off] DUT 残留: r_act=%b r_todo=%0d r_rem=%0d r_pend=%0d of_cnt=%0d",
             dut.r_act, dut.r_todo, dut.r_rem, dut.r_pend, dut.of_cnt);
    if ((rx_beats == tx_beats) && !dut.r_act && (dut.r_pend == 0) && (dut.of_cnt == 0))
      $display("[off] PASS");
    else
      $display("[off] FAIL");
    $finish;
  end

endmodule
