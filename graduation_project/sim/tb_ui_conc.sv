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

module tb_ui_conc;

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
  // ?175?+PHASE=<ps> ? sys_clk ?????????????????
  int unsigned p_phase = 0;
  initial begin
    void'($value$plusargs("PHASE=%d", p_phase));
    if (p_phase != 0) #(p_phase / 1000.0);
    forever #1.6667 sys_clk = ~sys_clk;
  end // ~300 MHz（MIG 参考）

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

  // ---------------- ?173 ????EV ? + OUT ? + ?? AXI slave?
  int unsigned p_ev  = 1;      // +EV=1 ? EV ???
  int unsigned p_out = 1;      // +OUT=1 ? OUT ???
  int unsigned ev_beats_done = 0, out_beats_done = 0;
  // ?177?? UI ???CLEAR??? scan ? UI ?? mig_ui_master ????
  int unsigned p_clr = 1;
  logic        clr_gen;
  logic        br_wr_req, br_wr_valid, br_wr_last, br_wr_ack, br_wr_ready, br_wr_commit;
  logic [ADDR_W-1:0] br_wr_addr;
  logic [7:0]  br_wr_beats;
  logic [DATA_W-1:0] br_wr_data;
  logic [DATA_W/8-1:0] br_wr_strb;
  logic        c_wr_req, c_wr_valid, c_wr_last, c_wr_ack;
  logic [ADDR_W-1:0] c_wr_addr; logic [7:0] c_wr_beats;

  // ?180????? SC ?-?-??? + ?????????????
  int unsigned p_pre_sc = 0;    // +PRE_SC=N ???? N ? SC ???
  int unsigned p_wr_lat = 20;    // +WR_LAT=N out ????????
  logic        sc_req_g, sc_gnt_g, sc_done_g;
  logic [1:0]  sc_tag_g;
  logic [ADDR_W-1:0] sc_addr_g;
  logic [2:0]  sc_ws_g;
  logic [31:0] sc_rlo_g, sc_rhi_g;

  int unsigned p_aps = 1;
  int unsigned p_aps2 = 1;                  // +APS=1 ? APS ????? AXI?? scan ? R ???
  logic        aps_req, aps_valid, aps_last;
  logic [63:0] aps_addr; logic [15:0] aps_bytes;
  logic [DATA_W-1:0] aps_data;
  logic        ev_req, ev_ack, ev_valid, ev_last, ev_ready;
  logic [63:0] ev_addr; logic [31:0] ev_beats;
  logic [DATA_W-1:0] ev_data;
  logic        out_req, out_gnt, out_done;
  logic [63:0] out_addr; logic [15:0] out_beats;
  logic [DATA_W-1:0] out_data; logic [DATA_W/8-1:0] out_strb;
  // AXI ???mux -> slave?
  logic [ID_W-1:0] axi_awid, axi_bid, axi_arid, axi_rid;
  logic [ADDR_W-1:0] axi_awaddr, axi_araddr;
  logic [7:0] axi_awlen, axi_arlen;
  logic [2:0] axi_awsize, axi_arsize;
  logic [1:0] axi_awburst, axi_arburst, axi_bresp, axi_rresp;
  logic axi_awvalid, axi_awready, axi_wvalid, axi_wready, axi_wlast, axi_bvalid, axi_bready;
  logic axi_arvalid, axi_arready, axi_rvalid, axi_rlast, axi_rready;
  logic [DATA_W-1:0] axi_wdata, axi_rdata;
  logic [DATA_W/8-1:0] axi_wstrb;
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
  assign abs_wr_gnt = abs_wr_req;
  // ?180?????? p_wr_lat ?????? AXI B ???
  int unsigned wr_wait = 0;
  logic        wr_pend = 1'b0;
  always @(posedge clk) begin
    if (!rst_n) begin wr_pend <= 1'b0; wr_wait <= 0; end
    else if (abs_wr_req & !wr_pend) begin wr_pend <= 1'b1; wr_wait <= p_wr_lat; end
    else if (wr_pend) begin
      if (wr_wait != 0) wr_wait <= wr_wait - 1;
      else wr_pend <= 1'b0;
    end
  end
  assign abs_wr_done = wr_pend & (wr_wait == 0);

  // ------------------------------------------------ u_mux_ui（三源仲裁，只用 scan）
  axi_master_mux_multi #(
    .ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W),
    .NUM_ENGINES(4), .USE_NATIVE_PL(1'b1)
  ) u_mux_ui (
    .clk(clk), .reset_n(rst_n),
    // EV / APS / SC / OUT 全部空闲
    .ev_rd_req(ev_req), .ev_rd_ack(ev_ack), .ev_rd_addr(ADDR_W'(ev_addr)), .ev_rd_beats(ev_beats),
    .ev_rd_data(ev_data), .ev_rd_valid(ev_valid), .ev_rd_last(ev_last), .ev_rd_ready(ev_ready),
    .sc_req(sc_req_g), .sc_req_tag(sc_tag_g), .sc_addr(sc_addr_g),
    .sc_wdata_lo('0), .sc_wdata_hi('0), .sc_word_sel(sc_ws_g),
    .sc_rdata_lo(sc_rlo_g), .sc_rdata_hi(sc_rhi_g), .sc_rd_val(), .sc_done(sc_done_g), .sc_gnt(sc_gnt_g),
    .sc_rd_val_tag(), .sc_done_tag(),
    .scan_rd_req(scan_rd_req), .scan_rd_ack(scan_rd_ack),
    .scan_rd_addr(ADDR_W'(scan_rd_addr)), .scan_rd_beats(scan_rd_beats),
    .scan_rd_data(scan_rd_data), .scan_rd_valid(scan_rd_valid), .scan_rd_last(scan_rd_last),
    .aps_rd_req(aps_req), .aps_rd_addr(ADDR_W'(aps_addr)), .aps_rd_bytes(aps_bytes),
    .aps_rd_data(aps_data), .aps_rd_valid(aps_valid), .aps_rd_last(aps_last),
    .out_wr_req(out_req_eff), .out_wr_addr(ADDR_W'(out_addr)), .out_wr_data(out_data),
    .out_wr_strb(out_strb), .out_wr_beats(8'(out_beats)), .out_wr_zero(1'b0),
    .out_wr_gnt(out_gnt), .out_wr_done(out_done),
    // AXI 主口（本 TB 不用，接常量）
    .m_axi_awid(axi_awid), .m_axi_awaddr(axi_awaddr), .m_axi_awlen(axi_awlen),
    .m_axi_awsize(axi_awsize), .m_axi_awburst(axi_awburst),
    .m_axi_awvalid(axi_awvalid), .m_axi_awready(axi_awready),
    .m_axi_wdata(axi_wdata), .m_axi_wstrb(axi_wstrb), .m_axi_wlast(axi_wlast),
    .m_axi_wvalid(axi_wvalid), .m_axi_wready(axi_wready),
    .m_axi_bid(axi_bid), .m_axi_bresp(axi_bresp), .m_axi_bvalid(axi_bvalid), .m_axi_bready(axi_bready),
    .m_axi_arid(axi_arid), .m_axi_araddr(axi_araddr), .m_axi_arlen(axi_arlen),
    .m_axi_arsize(axi_arsize), .m_axi_arburst(axi_arburst),
    .m_axi_arvalid(axi_arvalid), .m_axi_arready(axi_arready),
    .m_axi_rid(axi_rid), .m_axi_rdata(axi_rdata), .m_axi_rresp(axi_rresp),
    .m_axi_rlast(axi_rlast), .m_axi_rvalid(axi_rvalid), .m_axi_rready(axi_rready),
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
  wire sel_clr = (p_clr != 0) & c_wr_req;
  assign br_wr_req   = sel_clr ? c_wr_req   : ui_wr_req;
  assign br_wr_addr  = sel_clr ? c_wr_addr  : ui_wr_addr;
  assign br_wr_beats = sel_clr ? c_wr_beats : ui_wr_beats;
  assign br_wr_valid = sel_clr ? c_wr_valid : ui_wr_valid;
  assign br_wr_data  = sel_clr ? {DATA_W{1'b0}} : ui_wr_data;
  assign br_wr_strb  = sel_clr ? {DATA_W/8{1'b1}} : ui_wr_strb;
  assign br_wr_last  = sel_clr ? c_wr_last  : ui_wr_last;
  assign ui_wr_ack   = sel_clr ? 1'b0 : br_wr_ack;
  assign ui_wr_ready = sel_clr ? 1'b0 : br_wr_ready;
  assign ui_wr_commit= sel_clr ? 1'b0 : br_wr_commit;

  ui_async_bridge #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .UI_AW(UI_AW)) u_bridge (
    .clk(clk), .reset_n(rst_n),
    .rd_req(ui_rd_req), .rd_addr(ui_rd_addr), .rd_beats(ui_rd_beats), .rd_ack(ui_rd_ack),
    .rd_valid(br_rd_valid), .rd_data(br_rd_data), .rd_last(br_rd_last), .rd_ready(br_rd_ready),
    .wr_req(br_wr_req), .wr_addr(br_wr_addr), .wr_beats(br_wr_beats), .wr_ack(br_wr_ack),
    .wr_valid(br_wr_valid), .wr_data(br_wr_data), .wr_strb(br_wr_strb),
    .wr_last(br_wr_last), .wr_ready(br_wr_ready), .wr_commit(br_wr_commit),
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

  // ?174?mux ???scan ?????????? 0x138 SCAN_BEATS ???
  int unsigned scan_beats = 0;
  // ?182???/???????"?????" vs "??????"?
  int unsigned sc_req_cnt = 0, sc_ack_cnt = 0;
  // ?185?UI ?????mux?bridge???????????
  int unsigned cmd_req_cnt = 0, cmd_ack_cnt = 0;
  logic ui_req_d = 1'b0;
  always @(posedge clk) begin
    ui_req_d <= ui_rd_req;
    if (ui_rd_req & ~ui_req_d)   cmd_req_cnt <= cmd_req_cnt + 1;
    if (ui_rd_req & ui_rd_ack)   cmd_ack_cnt <= cmd_ack_cnt + 1;
  end
  logic        scan_req_d = 1'b0;
  always @(posedge clk) begin
    scan_req_d <= scan_rd_req;
    if (scan_rd_req & ~scan_req_d) sc_req_cnt <= sc_req_cnt + 1;
    if (scan_rd_ack)               sc_ack_cnt <= sc_ack_cnt + 1;
  end

  // ?182????"????"?? OUT ???? IFQ???"????"
  int unsigned p_jam = 1;
  logic        burst_req = 1'b0;
  assign out_req_eff = out_req | burst_req;
  initial begin
    void'($value$plusargs("JAM=%d", p_jam));
    if (p_jam != 0) begin
      wait (rst_n === 1'b1);
      wait (scan_beats >= (p_beats - 32));
      burst_req <= 1'b1;
      repeat (400) @(posedge clk);
      burst_req <= 1'b0;
    end
  end
  always @(posedge clk) if (rst_n & scan_rd_valid) scan_beats <= scan_beats + 1;

  // §186：专抓"弹出但没落到 scan"的那一拍（用真实弹出条件 br_rd_valid & br_rd_ready）
  int unsigned n_lost = 0;
  always @(posedge clk) begin
    if (rst_n & br_rd_valid & br_rd_ready & !scan_rd_valid) begin
      n_lost <= n_lost + 1;
      $display("[LOST] t=%0t last=%b ifq_empty=%b hkind=%0d hbeats=%0d sc_act=%b scan_req=%b ui_rd_ready=%b br_rd_ready=%b stall=%b",
               $time, br_rd_last, u_mux_ui.ifq_empty, u_mux_ui.ifq_hkind,
               u_mux_ui.ifq_hbeats, u_mux_ui.ui_sc_act, scan_rd_req,
               ui_rd_ready, br_rd_ready, stall);
    end
  end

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
    void'($value$plusargs("EV=%d",    p_ev));
    void'($value$plusargs("OUT=%d",   p_out));
    void'($value$plusargs("APS=%d",   p_aps));
    void'($value$plusargs("AXI_LAT=%d", p_axi_lat));
    void'($value$plusargs("CLR=%d", p_clr));
    void'($value$plusargs("PRE_SC=%d", p_pre_sc));
    void'($value$plusargs("WR_LAT=%d", p_wr_lat));
    $display("[ui] BEATS=%0d STALL=%0d%% GAP=%0d SEED=%0d", p_beats, p_stall, p_gap, p_seed);

    #100 rst_n = 1'b1;
    wait (calib_done === 1'b1);
    $display("[ui] MIG calib done @%0t", $time);

    @(posedge clk);
    // ??180?????? N ? SC ???????? EV ????-?-??
    sc_req_g = 1'b0; sc_tag_g = 2'd0; sc_addr_g = '0; sc_ws_g = 3'd0;
    if (p_pre_sc != 0) begin
      $display("[ui] pre-scan SC x%0d ...", p_pre_sc);
      repeat (p_pre_sc) begin
        @(posedge clk);
        sc_req_g  <= 1'b1;
        sc_addr_g <= 64'h0000_0000_0500_0000;
        sc_tag_g  <= 2'd0;
        sc_ws_g   <= 3'd0;
        @(posedge clk);
        while (!sc_gnt_g) @(posedge clk);
        sc_req_g <= 1'b0;
        while (!sc_done_g) @(posedge clk);
        repeat (2) @(posedge clk);
      end
      $display("[ui] pre-scan done");
    end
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
    $display("[ui] ?mux ???SCAN_BEATS=%0d (?? %0d) %s", scan_beats, p_beats, (scan_beats == p_beats) ? "OK" : "??");
    $display("[ui] ?UI???CMD_REQ=%0d CMD_ACK=%0d", cmd_req_cnt, cmd_ack_cnt);
    $finish;
  end


  // ==========================================================================
  //  ?173 ?? AXI slave????????????? mux ? AXI ???????
  // ==========================================================================
  assign axi_awready = 1'b1;
  assign axi_wready  = 1'b1;
  assign axi_bresp   = 2'b00;
  assign axi_rresp   = 2'b00;
  assign axi_bid     = axi_awid;
  assign axi_rid     = axi_arid;

  int unsigned p_axi_lat = 0;      // +AXI_LAT=<clk> ?? PS HP0 ???
  int unsigned lat_cnt = 0;
  logic        r_wait = 1'b0;
  logic [7:0]  r_left = 8'd0;
  logic        r_busy = 1'b0;
  logic [7:0]  w_left = 8'd0;
  wire  ar_busy_w = r_wait | r_busy;
  assign axi_arready = ~ar_busy_w;

  always @(posedge clk) begin
    if (!rst_n) begin
      axi_rvalid <= 1'b0; axi_rlast <= 1'b0; axi_rdata <= '0;
      axi_bvalid <= 1'b0; r_left <= 8'd0; r_busy <= 1'b0; w_left <= 8'd0;
      r_wait <= 1'b0; lat_cnt <= 0;
    end else begin
      // ---- R ????? AR ?? (arlen+1) ?
      if (axi_arvalid & axi_arready) begin
        r_left <= axi_arlen; lat_cnt <= p_axi_lat; r_wait <= 1'b1;
      end else if (r_wait) begin
        if (lat_cnt != 0) lat_cnt <= lat_cnt - 1;
        else begin r_wait <= 1'b0; r_busy <= 1'b1; end
      end
      if (r_busy) begin
        axi_rvalid <= 1'b1;
        axi_rdata  <= {DATA_W{1'b0}} | 32'hE7E7_0000 | {DATA_W-32{1'b0}};
        axi_rlast  <= (r_left == 8'd0);
        if (axi_rready) begin
          if (r_left == 8'd0) begin r_busy <= 1'b0; axi_rvalid <= 1'b0; axi_rlast <= 1'b0; end
          else r_left <= r_left - 8'd1;
        end
      end else begin
        axi_rvalid <= 1'b0; axi_rlast <= 1'b0;
      end

      // ---- B ???? W ???????? B
      if (axi_wvalid && axi_wready && axi_wlast) w_left <= 8'd1;
      if (w_left != 8'd0) begin
        axi_bvalid <= 1'b1;
        if (axi_bready) begin axi_bvalid <= 1'b0; w_left <= 8'd0; end
      end
    end
  end

  // ==========================================================================
  //  ?173 EV ??????? 8 ?????????
  // ==========================================================================
  int unsigned ev_rd_cnt = 0;
  initial begin
    ev_req = 1'b0; ev_addr = '0; ev_beats = 32'd0; ev_ready = 1'b0;
    if (p_ev != 0) begin
      wait (rst_n === 1'b1);
      forever begin
        @(posedge clk);
        ev_req   <= 1'b1;
        ev_addr  <= 64'h0000_0000_0100_0000 + 64'(ev_rd_cnt * 64);
        ev_beats <= 32'd8;
        ev_ready <= (($urandom_range(0,99)) > 5);   // 5% ??
        @(posedge clk);
        while (!ev_ack) @(posedge clk);
        ev_req <= 1'b0;
        // ?????? 8 ?
        for (int i = 0; i < 8; i++) begin
          @(posedge clk);
          while (!ev_valid) @(posedge clk);
        end
        ev_rd_cnt++;
        repeat (($urandom_range(0,20))) @(posedge clk);
      end
    end
  end

  // ==========================================================================
  //  ?173 OUT ?????? 16 ??
  // ==========================================================================
  int unsigned out_wr_cnt = 0;
  initial begin
    out_req = 1'b0; out_addr = '0; out_data = '0; out_strb = '1; out_beats = 16'd0;
    if (p_out != 0) begin
      wait (rst_n === 1'b1);
      repeat (200) @(posedge clk);
      forever begin
        out_req   <= 1'b1;
        out_addr  <= 64'h0000_0000_0700_0000 + 64'(out_wr_cnt * 512);
        out_data  <= {DATA_W{1'b0}} | 32'h1234_0000 | {DATA_W-32{1'b0}};
        out_strb  <= {DATA_W/8{1'b1}};
        out_beats <= 256;
        @(posedge clk);
        while (!out_gnt) @(posedge clk);
        out_req <= 1'b0;
        while (!out_done) @(posedge clk);
        out_wr_cnt++;
        repeat (($urandom_range(0,4))) @(posedge clk);
      end
    end
  end


  // ==========================================================================
  //  ?176 APS ??????????? LDR ? APS ??? scan ??? R ???
  // ==========================================================================
  int unsigned aps_rd_cnt = 0;
  initial begin
    aps_req = 1'b0; aps_addr = '0; aps_bytes = 16'd0;
    if (p_aps != 0) begin
      wait (rst_n === 1'b1);
      repeat (100) @(posedge clk);
      forever begin
        aps_req   <= 1'b1;
        aps_addr  <= 64'h0000_0000_0200_0000 + 64'(aps_rd_cnt * 3840);
        aps_bytes <= 16'd2400;
        @(posedge clk);
        while (!aps_req) @(posedge clk);
        aps_req <= 1'b0;
        // ??????????valid ????????
        @(posedge clk);
        while (!aps_last) @(posedge clk);
        aps_rd_cnt++;
        repeat (($urandom_range(0,8))) @(posedge clk);
      end
    end
  end

  // ==========================================================================
  //  ?177 CLEAR ??????? 256 ???????? UI ???
  // ==========================================================================
  initial begin
    c_wr_req = 1'b0; c_wr_addr = '0; c_wr_beats = 8'd255; c_wr_valid = 1'b0;
    c_wr_last = 1'b0; clr_gen = 1'b0;
    if (p_clr != 0) begin
      wait (rst_n === 1'b1);
      repeat (300) @(posedge clk);
      forever begin
        // ? 64 KB ?????? CLEAR ??????
        c_wr_addr <= 64'h0000_0000_0500_0000;
        c_wr_beats <= 8'd255;
        c_wr_req  <= 1'b1;
        @(posedge clk);
        while (!c_wr_ack) @(posedge clk);
        c_wr_req <= 1'b0;
        for (int i = 0; i < 256; i++) begin
          c_wr_valid <= 1'b1;
          c_wr_last  <= (i == 255);
          @(posedge clk);
          while (!br_wr_ready) @(posedge clk);
        end
        c_wr_valid <= 1'b0; c_wr_last <= 1'b0;
        repeat (4) @(posedge clk);
      end
    end
  end
endmodule
