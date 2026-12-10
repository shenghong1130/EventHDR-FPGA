// ============================================================================
//  tb_ui_path.sv —— UI 读通路专项 TB（§170 定位「少收 32 拍」）
//
//  链路（与 efhi_preprocess_top 内一致）：
//    absmax_quant ──scan_rd_*──► axi_master_mux_multi(USE_NATIVE_PL=1, u_mux_ui)
//                                     │ ui_rd_*
//                                     ▼
//                              ui_async_bridge（100 MHz ↔ ui_clk 异步 FIFO）
//                                     │ app_*
//                                     ▼
//                              mig_ui_master ──app_*──► ddr4_0（官方 MIG IP）
//
//  压力（plusarg）：+BEATS=300000  +STALL=0(反压%)  +GAP=0(周期性空洞)  +SEED=
//  判据：ASKED=Σ(rd_beats+1) 与 SEEN=收到拍数 是否都等于 BEATS
//        ASKED==BEATS 而 SEEN 少 ⇒ 桥/主控少送；ASKED 就少 ⇒ 引擎少问
//
//  编译（必须用板级 TB 那套库，官方 MIG 网表在 xil_defaultlib）：
//    vlog -sv -work work_ui +incdir+../rtl ../rtl/rtl/absmax_quant.sv \
//         ../rtl/rtl/axi_master_mux_multi.sv ../rtl/rtl/ui_async_bridge.sv \
//         ../rtl/rtl/mig_ui_master.sv ../rtl/tb/tb_ui_path.sv
//    vsim -c -L xil_defaultlib -L unisims_ver -L unimacro_ver -L secureip -L xpm \
//         work_ui.tb_ui_path xil_defaultlib.glbl -do "run 20ms; quit -f"
// ============================================================================
`timescale 1ns / 1ps

module tb_ui_path;

  localparam int ADDR_W = 40;
  localparam int DATA_W = 256;
  localparam int ID_W   = 4;
  localparam int UI_AW  = 29;
  localparam int UI_DW  = 256;
  localparam int BEAT_B = 32;

  int unsigned p_beats = 300000;
  int unsigned p_stall = 0;
  int unsigned p_gap   = 0;
  int unsigned p_seed  = 32'h1234_5678;

  // ------------------------------------------------ 时钟 / 复位
  logic clk = 1'b0;
  always #5 clk = ~clk;              // 100 MHz

  logic sys_clk = 1'b0;
  always #1.6667 sys_clk = ~sys_clk; // ~300 MHz（MIG 参考）

  logic rst_n = 1'b0;

  // ------------------------------------------------ 官方 MIG
  logic [UI_AW-1:0] app_addr;
  logic [2:0]       app_cmd;
  logic             app_en, app_hi_pri, app_rdy;
  logic [UI_DW-1:0] app_wdf_data, app_rd_data;
  logic             app_wdf_end, app_wdf_wren, app_rd_data_end, app_rd_data_valid, app_wdf_rdy;
  logic [UI_DW/8-1:0] app_wdf_mask;

  logic         calib_done, ui_clk, ui_clk_sync_rst, dbg_clk;
  logic [511:0] dbg_bus;

  logic         ddr4_act_n, ddr4_reset_n;
  logic [16:0]  ddr4_adr;
  logic [1:0]   ddr4_ba;
  logic [0:0]   ddr4_bg, ddr4_cke, ddr4_odt, ddr4_cs_n, ddr4_ck_t, ddr4_ck_c;
  wire  [3:0]   ddr4_dm_dbi_n, ddr4_dqs_c, ddr4_dqs_t;
  wire  [31:0]  ddr4_dq;

  ddr4_0 u_ddr4 (
    .sys_rst                   (~rst_n),
    .c0_sys_clk_i              (sys_clk),
    .c0_ddr4_act_n             (ddr4_act_n),
    .c0_ddr4_adr               (ddr4_adr),
    .c0_ddr4_ba                (ddr4_ba),
    .c0_ddr4_bg                (ddr4_bg),
    .c0_ddr4_cke               (ddr4_cke),
    .c0_ddr4_odt               (ddr4_odt),
    .c0_ddr4_cs_n              (ddr4_cs_n),
    .c0_ddr4_ck_t              (ddr4_ck_t),
    .c0_ddr4_ck_c              (ddr4_ck_c),
    .c0_ddr4_reset_n           (ddr4_reset_n),
    .c0_ddr4_dm_dbi_n          (ddr4_dm_dbi_n),
    .c0_ddr4_dq                (ddr4_dq),
    .c0_ddr4_dqs_c             (ddr4_dqs_c),
    .c0_ddr4_dqs_t             (ddr4_dqs_t),
    .c0_init_calib_complete    (calib_done),
    .c0_ddr4_ui_clk            (ui_clk),
    .c0_ddr4_ui_clk_sync_rst   (ui_clk_sync_rst),
    .dbg_clk                   (dbg_clk),
    .c0_ddr4_app_addr          (app_addr),
    .c0_ddr4_app_cmd           (app_cmd),
    .c0_ddr4_app_en            (app_en),
    .c0_ddr4_app_hi_pri        (app_hi_pri),
    .c0_ddr4_app_wdf_data      (app_wdf_data),
    .c0_ddr4_app_wdf_end       (app_wdf_end),
    .c0_ddr4_app_wdf_mask      (app_wdf_mask),
    .c0_ddr4_app_wdf_wren      (app_wdf_wren),
    .c0_ddr4_app_rd_data       (app_rd_data),
    .c0_ddr4_app_rd_data_end   (app_rd_data_end),
    .c0_ddr4_app_rd_data_valid (app_rd_data_valid),
    .c0_ddr4_app_rdy           (app_rdy),
    .c0_ddr4_app_wdf_rdy       (app_wdf_rdy),
    .dbg_bus                   (dbg_bus)
  );

  assign app_hi_pri = 1'b0;

  logic ui_rst_n;
  assign ui_rst_n = ~ui_clk_sync_rst;

  // ------------------------------------------------ DUT 互连
  // absmax_quant ↔ mux（scan）
  logic        scan_rd_req, scan_rd_ack, scan_rd_valid, scan_rd_last;
  logic [63:0] scan_rd_addr;
  logic [31:0] scan_rd_beats;
  logic [DATA_W-1:0] scan_rd_data;
  logic        scan_start;

  // mux ↔ bridge（UI 读）
  logic        ui_rd_req, ui_rd_ack, ui_rd_valid, ui_rd_last, ui_rd_ready;
  // ?170 ?????bridge ???? ? ?? ? mux??? ready?????
  logic        br_rd_valid, br_rd_last, br_rd_ready;
  logic [DATA_W-1:0] br_rd_data;
  logic        stall;
  logic [ADDR_W-1:0] ui_rd_addr;
  logic [19:0] ui_rd_beats;
  logic [DATA_W-1:0] ui_rd_data;

  // mux ↔ bridge（UI 写，本 TB 空闲）
  logic        ui_wr_req, ui_wr_valid, ui_wr_last, ui_wr_ack, ui_wr_ready, ui_wr_commit;
  logic [ADDR_W-1:0] ui_wr_addr;
  logic [7:0]  ui_wr_beats;
  logic [DATA_W-1:0] ui_wr_data;
  logic [DATA_W/8-1:0] ui_wr_strb;

  // absmax_quant 写口（本 TB 不验，接 mux 的 out 写口会引入额外依赖 ⇒ 悬空但给 gnt/done）
  logic        abs_wr_req, abs_wr_gnt, abs_wr_done;
  logic [63:0] abs_wr_addr;
  logic [DATA_W-1:0] abs_wr_data;
  logic [DATA_W/8-1:0] abs_wr_strb;

  // ------------------------------------------------ absmax_quant（扫描引擎）
  absmax_quant #(.DATA_W(DATA_W)) u_abs (
    .clk            (clk),
    .reset_n        (rst_n),
    .start          (scan_start),
    .scratch_base   (64'h0000_0000_0800_0000),
    .out_addr       (64'h0000_0000_0700_0000),
    .elem_count     (p_beats * 8),
    .legacy_round   (1'b0),
    .rd_req         (scan_rd_req),
    .rd_addr        (scan_rd_addr),
    .rd_beats       (scan_rd_beats),
    .rd_data        (scan_rd_data),
    .rd_valid       (scan_rd_valid),
    .rd_last        (scan_rd_last),
    .rd_ack         (scan_rd_ack),
    .wr_req         (abs_wr_req),
    .wr_addr        (abs_wr_addr),
    .wr_data        (abs_wr_data),
    .wr_strb        (abs_wr_strb),
    .wr_gnt         (abs_wr_gnt),
    .wr_done        (abs_wr_done),
    .absmax         (),
    .out_bytes      (),
    .busy           (),
    .scan_done      (),
    .done           (),
    .clip_seen      ()
  );

  // 写口：立即受理并完成（只验读通路；写侧另测）
  assign abs_wr_gnt  = abs_wr_req;
  assign abs_wr_done = abs_wr_req;

  // ------------------------------------------------ u_mux_ui（三源仲裁，只用 scan）
  axi_master_mux_multi #(
    .ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W),
    .NUM_ENGINES(4), .USE_NATIVE_PL(1'b1)
  ) u_mux_ui (
    .clk(clk), .reset_n(rst_n),
    // EV / APS / SC / OUT 全部空闲
    .ev_rd_req(1'b0), .ev_rd_ack(), .ev_rd_addr('0), .ev_rd_beats(32'd0),
    .ev_rd_data(), .ev_rd_valid(), .ev_rd_last(), .ev_rd_ready(1'b1),
    .sc_req(1'b0), .sc_req_tag(2'd0), .sc_addr('0),
    .sc_wdata_lo('0), .sc_wdata_hi('0), .sc_word_sel('0),
    .sc_rdata_lo(), .sc_rdata_hi(), .sc_rd_val(), .sc_done(), .sc_gnt(),
    .sc_rd_val_tag(), .sc_done_tag(),
    .scan_rd_req(scan_rd_req), .scan_rd_ack(scan_rd_ack),
    .scan_rd_addr(ADDR_W'(scan_rd_addr)), .scan_rd_beats(scan_rd_beats),
    .scan_rd_data(scan_rd_data), .scan_rd_valid(scan_rd_valid), .scan_rd_last(scan_rd_last),
    .aps_rd_req(1'b0), .aps_rd_addr('0), .aps_rd_bytes(16'd0),
    .aps_rd_data(), .aps_rd_valid(), .aps_rd_last(),
    .out_wr_req(1'b0), .out_wr_addr('0), .out_wr_data('0), .out_wr_strb('0),
    .out_wr_beats(8'd0), .out_wr_zero(1'b0), .out_wr_gnt(), .out_wr_done(),
    // AXI 主口（本 TB 不用，接常量）
    .m_axi_awid(), .m_axi_awaddr(), .m_axi_awlen(), .m_axi_awsize(), .m_axi_awburst(),
    .m_axi_awvalid(), .m_axi_awready(1'b0),
    .m_axi_wdata(), .m_axi_wstrb(), .m_axi_wlast(), .m_axi_wvalid(), .m_axi_wready(1'b0),
    .m_axi_bid(ID_W'(0)), .m_axi_bresp(2'b00), .m_axi_bvalid(1'b0), .m_axi_bready(),
    .m_axi_arid(), .m_axi_araddr(), .m_axi_arlen(), .m_axi_arsize(), .m_axi_arburst(),
    .m_axi_arvalid(), .m_axi_arready(1'b0),
    .m_axi_rid(ID_W'(0)), .m_axi_rdata('0), .m_axi_rresp(2'b00),
    .m_axi_rlast(1'b0), .m_axi_rvalid(1'b0), .m_axi_rready(),
    .outstanding_cnt(), .axi_err_code(), .axi_err_sub(), .axi_err_addr(),
    .axi_err_info(), .axi_err_log(), .axi_err_meta(),
    // UI 读
    .ui_rd_req(ui_rd_req), .ui_rd_addr(ui_rd_addr), .ui_rd_beats(ui_rd_beats),
    .ui_rd_ack(ui_rd_ack), .ui_rd_data(ui_rd_data), .ui_rd_valid(ui_rd_valid),
    .ui_rd_last(ui_rd_last), .ui_rd_ready(ui_rd_ready),
    // UI 写（空闲）
    .ui_wr_req(ui_wr_req), .ui_wr_addr(ui_wr_addr), .ui_wr_beats(ui_wr_beats),
    .ui_wr_valid(ui_wr_valid), .ui_wr_ack(ui_wr_ack),
    .ui_wr_data(ui_wr_data), .ui_wr_strb(ui_wr_strb), .ui_wr_last(ui_wr_last),
    .ui_wr_ready(ui_wr_ready), .ui_wr_commit(ui_wr_commit)
  );

  // ------------------------------------------------ ui_async_bridge
  ui_async_bridge #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .UI_AW(UI_AW)) u_bridge (
    .clk(clk), .reset_n(rst_n),
    .rd_req(ui_rd_req), .rd_addr(ui_rd_addr), .rd_beats(ui_rd_beats), .rd_ack(ui_rd_ack),
    .rd_valid(br_rd_valid), .rd_data(br_rd_data), .rd_last(br_rd_last), .rd_ready(br_rd_ready),
    .wr_req(ui_wr_req), .wr_addr(ui_wr_addr), .wr_beats(ui_wr_beats), .wr_ack(ui_wr_ack),
    .wr_valid(ui_wr_valid), .wr_data(ui_wr_data), .wr_strb(ui_wr_strb),
    .wr_last(ui_wr_last), .wr_ready(ui_wr_ready), .wr_commit(ui_wr_commit),
    .clk_ui(ui_clk), .reset_ui_n(ui_rst_n), .init_calib_complete(calib_done),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_rdy(app_wdf_rdy), .app_wdf_mask(app_wdf_mask),
    .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_data_valid),
    .app_rd_data_end(app_rd_data_end)
  );

  // ------------------------------------------------ 统计 / 判据
  // ------------------------------------------------ ??????170?
  int unsigned beat_idx = 0;
  always @(posedge clk) begin
    if (!rst_n) begin
      stall    <= 1'b0;
      beat_idx <= 0;
    end else begin
      if (br_rd_valid & br_rd_ready) beat_idx <= beat_idx + 1;
      if (p_stall > 0)    stall <= (($urandom_range(0,99)) < p_stall);
      else if (p_gap > 0) stall <= ((beat_idx % p_gap) == (p_gap - 1));
      else                stall <= 1'b0;
    end
  end

  assign ui_rd_valid = br_rd_valid;
  assign ui_rd_data  = br_rd_data;
  assign ui_rd_last  = br_rd_last;
  assign br_rd_ready = ui_rd_ready && !stall;   // ??? ready????????

  int unsigned asked_beats = 0;
  int unsigned seen_beats  = 0;
  int unsigned rev_cnt     = 0;
  longint      addr_prev   = -1;

  always @(posedge clk) begin
    if (rst_n) begin
      if (ui_rd_req && ui_rd_ack) begin
        asked_beats <= asked_beats + int'(ui_rd_beats) + 1;
        if (longint'(ui_rd_addr) <= addr_prev) rev_cnt <= rev_cnt + 1;
        addr_prev   <= longint'(ui_rd_addr);
      end
      if (br_rd_valid && br_rd_ready) seen_beats <= seen_beats + 1;
    end
  end

  initial begin
    void'($value$plusargs("BEATS=%d", p_beats));
    void'($value$plusargs("STALL=%d", p_stall));
    void'($value$plusargs("GAP=%d",   p_gap));
    void'($value$plusargs("SEED=%d",  p_seed));
    $display("[ui] BEATS=%0d STALL=%0d%% GAP=%0d SEED=%0d", p_beats, p_stall, p_gap, p_seed);

    #100 rst_n = 1'b1;
    wait (calib_done === 1'b1);
    $display("[ui] MIG calib done @%0t", $time);

    @(posedge clk);
    scan_start <= 1'b1;
    @(posedge clk);
    scan_start <= 1'b0;

    // 等扫描读完（seen 达到期望或超时）
    fork : wait_done
      begin
        wait (seen_beats >= p_beats);
        $display("[ui] seen 达到目标 @%0t", $time);
      end
      begin
        #20ms;
        $display("[ui] 超时（20 ms）");
      end
    join_any
    disable wait_done;

    #1000;
    $display("[ui] === 结果 === ASKED=%0d SEEN=%0d 目标=%0d 地址倒退=%0d",
             asked_beats, seen_beats, p_beats, rev_cnt);
    if (asked_beats == p_beats && seen_beats == p_beats && rev_cnt == 0)
      $display("[ui] TEST_PASS");
    else if (asked_beats == p_beats && seen_beats > p_beats)
      $display("[ui] TEST_FAIL: ?? %0d ??SEEN > ???", seen_beats - p_beats);
    else if (asked_beats == p_beats && seen_beats < p_beats)
      $display("[ui] TEST_FAIL: 桥/主控少送（ASKED 足、SEEN 缺 %0d 拍）", p_beats - seen_beats);
    else
      $display("[ui] TEST_FAIL: 引擎少问（ASKED 只有 %0d）", asked_beats);
    $finish;
  end

endmodule
