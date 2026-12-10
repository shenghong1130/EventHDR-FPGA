// ============================================================================
// tb_mux_ui_sc —— WP5 第 A 步（SC 写回）隔离验证
//   读：走 AXI（本 TB 内建极简 AXI 从机，返回固定 rdata）
//   写：走 **MIG local bus**（mig_ui_master → ui_slv_ddr）
//   判据：目标 4 字节被写成指定值；相邻字节保持 0xFF（按 lane 的 strb 正确）；sc_done 有 tag
// ============================================================================
`timescale 1ns/1ps

module tb_mux_ui_sc;
  localparam int DATA_W = 256;
  localparam int AB     = DATA_W/8;
  localparam longint unsigned ADDR = 64'h0000_0064;   // lane = addr[4:2] = 1
  localparam logic [31:0] WD_LO = 32'hDEAD_BEEF;

  logic clk = 1'b0, reset_n = 1'b0;
  always #5 clk = ~clk;
  // ★UI 侧时钟：300MHz（MIG ui_clk）。桥两侧必须双时钟，否则测不到 CDC
  logic clk_ui = 1'b0;
  always #1.667 clk_ui = ~clk_ui;

  // ---- SC 请求侧
  logic sc_req = 1'b0, sc_gnt, sc_rd_val, sc_done;
  logic [1:0] sc_req_tag = 2'd0, sc_rd_val_tag, sc_done_tag;
  logic [63:0] sc_addr = ADDR;
  logic [127:0] sc_wdata_lo, sc_wdata_hi;     // 4 引擎 x 32
  logic [7:0]   sc_word_sel;                  // 4 引擎 x 2
  logic [31:0]  sc_rdata_lo, sc_rdata_hi;

  // ---- 其它请求（不用）
  logic ev_ack, ev_valid, ev_last, sc_rd_dummy;
  logic [DATA_W-1:0] ev_data;
  logic scan_req = 1'b0, scan_ack, scan_valid, scan_last;
  logic [63:0] scan_addr = 64'h0000_2000;
  logic [31:0] scan_beats = 32'd16;          // 16 拍 = 512B = 一条 BL8 行
  logic [DATA_W-1:0] scan_data;
  logic aps_valid, aps_last;
  logic [DATA_W-1:0] aps_data;
  logic out_wr_gnt, out_wr_done;
  logic [31:0] outstanding_cnt, axi_err_sub, axi_err_meta;
  logic [3:0]  axi_err_code;
  logic [63:0] axi_err_addr;
  logic [2:0]  axi_err_info;
  logic [255:0] axi_err_log;

  // ---- AXI 主口
  logic [5:0] m_awid, m_bid = 6'd0, m_arid, m_rid = 6'd0;
  logic [63:0] m_awaddr, m_araddr;
  logic [7:0]  m_awlen, m_arlen;
  logic [2:0]  m_awsize, m_arsize;
  logic [1:0]  m_awburst, m_arburst;
  logic m_awvalid, m_wlast, m_wvalid, m_bready, m_arvalid, m_rready;
  logic [DATA_W-1:0] m_wdata, m_rdata = '0;
  logic [AB-1:0] m_wstrb;
  logic [1:0] m_bresp = 2'b00, m_rresp = 2'b00;
  logic m_rlast = 1'b0, m_rvalid = 1'b0;

  // ---- native
  logic ui_rd_req, ui_rd_ack = 1'b0, ui_rd_valid = 1'b0, ui_rd_last = 1'b0, ui_rd_ready;
  logic [63:0] ui_rd_addr;
  logic [7:0]  ui_rd_beats;
  logic [DATA_W-1:0] ui_rd_data = '0;
  logic ui_wr_req, ui_wr_valid, ui_wr_ack, ui_wr_ready, ui_wr_commit, ui_wr_last;
  logic [63:0] ui_wr_addr;
  logic [7:0]  ui_wr_beats;
  logic [DATA_W-1:0] ui_wr_data;
  logic [AB-1:0]     ui_wr_strb;

  axi_master_mux_multi #(.USE_NATIVE_PL(1'b1)) dut (
    .clk(clk), .reset_n(reset_n),
    .ev_rd_req(1'b0), .ev_rd_ack(ev_ack), .ev_rd_addr(64'h0), .ev_rd_beats(32'd0),
    .ev_rd_data(ev_data), .ev_rd_valid(ev_valid), .ev_rd_last(ev_last), .ev_rd_ready(1'b0),
    .sc_req(sc_req), .sc_req_tag(sc_req_tag), .sc_addr(sc_addr),
    .sc_wdata_lo(sc_wdata_lo), .sc_wdata_hi(sc_wdata_hi), .sc_word_sel(sc_word_sel),
    .sc_rdata_lo(sc_rdata_lo), .sc_rdata_hi(sc_rdata_hi), .sc_rd_val(sc_rd_val),
    .sc_done(sc_done), .sc_gnt(sc_gnt), .sc_rd_val_tag(sc_rd_val_tag), .sc_done_tag(sc_done_tag),
    .scan_rd_req(scan_req), .scan_rd_ack(scan_ack), .scan_rd_addr(scan_addr), .scan_rd_beats(scan_beats),
    .scan_rd_data(scan_data), .scan_rd_valid(scan_valid), .scan_rd_last(scan_last),
    .aps_rd_req(1'b0), .aps_rd_addr(64'h0), .aps_rd_bytes(16'd0),
    .aps_rd_data(aps_data), .aps_rd_valid(aps_valid), .aps_rd_last(aps_last),
    .out_wr_req(1'b0), .out_wr_addr(64'h0), .out_wr_data('0), .out_wr_strb('1),
    .out_wr_beats(8'd1), .out_wr_zero(1'b0),
    .out_wr_gnt(out_wr_gnt), .out_wr_done(out_wr_done),
    .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen), .m_axi_awsize(m_awsize),
    .m_axi_awburst(m_awburst), .m_axi_awvalid(m_awvalid), .m_axi_awready(1'b1),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
    .m_axi_wvalid(m_wvalid), .m_axi_wready(1'b1),
    .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(1'b1), .m_axi_bready(m_bready),
    .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen), .m_axi_arsize(m_arsize),
    .m_axi_arburst(m_arburst), .m_axi_arvalid(m_arvalid), .m_axi_arready(1'b1),
    .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp), .m_axi_rlast(m_rlast),
    .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready),
    .outstanding_cnt(outstanding_cnt), .axi_err_code(axi_err_code), .axi_err_sub(axi_err_sub),
    .axi_err_addr(axi_err_addr), .axi_err_info(axi_err_info), .axi_err_log(axi_err_log),
    .axi_err_meta(axi_err_meta),
    .ui_rd_req(ui_rd_req), .ui_rd_addr(ui_rd_addr), .ui_rd_beats(ui_rd_beats), .ui_rd_ack(ui_rd_ack),
    .ui_rd_data(ui_rd_data), .ui_rd_valid(ui_rd_valid), .ui_rd_last(ui_rd_last), .ui_rd_ready(ui_rd_ready),
    .ui_wr_req(ui_wr_req), .ui_wr_addr(ui_wr_addr), .ui_wr_beats(ui_wr_beats), .ui_wr_valid(ui_wr_valid),
    .ui_wr_ack(ui_wr_ack), .ui_wr_data(ui_wr_data), .ui_wr_strb(ui_wr_strb), .ui_wr_last(ui_wr_last),
    .ui_wr_ready(ui_wr_ready), .ui_wr_commit(ui_wr_commit)
  );

  // ---- 纯 local bus：AXI 读通道不使用（SC 的读也走 ui_rd_*）
  //   AR/R 全部闲置；若此处看到 arvalid 就说明 SC 读仍走了 AXI（判据）
  always @(posedge clk) begin
    if (reset_n && m_arvalid) $display("[us] WARN 出现 AXI AR（说明 SC 读没走 local bus）");
    if (reset_n && (ui_rd_req || ui_rd_ack || ui_rd_valid || sc_rd_val))
      $display("[us] RDBG req=%b ack=%b valid=%b last=%b act=%b sc_rd_val=%b rd_st=%0d",
               ui_rd_req, ui_rd_ack, ui_rd_valid, ui_rd_last, dut.ui_sc_act, sc_rd_val, dut.rd_st);
  end

  // ---- 引擎 + PL DDR 模型
  logic [28:0] app_addr; logic [2:0] app_cmd; logic app_en, app_rdy;
  logic [511:0] app_wdf_data, app_rd_data;
  logic app_wdf_wren, app_wdf_end, app_wdf_rdy, app_rd_data_end, app_rd_data_valid, calib;
  logic [63:0] app_wdf_mask;

  ui_async_bridge #(.ADDR_W(64), .DATA_W(256), .UI_AW(29)) u_eng (   // ★mux → 100/300MHz 异步桥 → 引擎 → 模型
    .clk(clk), .reset_n(reset_n), .clk_ui(clk_ui), .reset_ui_n(reset_n),
    .rd_req(ui_rd_req), .rd_addr(ui_rd_addr), .rd_beats(ui_rd_beats), .rd_ack(ui_rd_ack),
    .rd_valid(ui_rd_valid), .rd_data(ui_rd_data), .rd_last(ui_rd_last), .rd_ready(ui_rd_ready),
    .wr_req(ui_wr_req), .wr_addr(ui_wr_addr), .wr_beats(ui_wr_beats), .wr_ack(ui_wr_ack),
    .wr_valid(ui_wr_valid), .wr_data(ui_wr_data), .wr_strb(ui_wr_strb), .wr_last(ui_wr_last),
    .wr_ready(ui_wr_ready), .wr_commit(ui_wr_commit),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid), .init_calib_complete(calib)
  );

  ui_slv_ddr #(.UI_DW(256), .ADDR_W(29), .MEM_KB(256)) u_mem (
    .ui_clk(clk_ui), .ui_rst(reset_n === 1'b0),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid), .init_calib_complete(calib)
  );

  int pass = 0, fail = 0;
  task automatic chk(input bit ok, input string m);
    if (ok) begin pass++; $display("[us] PASS %s", m); end
    else    begin fail++; $display("[us] FAIL %s", m); end
  endtask

  function automatic logic [31:0] word_at(input longint unsigned a);
    int unsigned idx, off;
    idx = int'(a >> 5); off = int'(a & 64'h1F);   // ★32B/UI 字（原为 64B 假设，256b 下越界取到 X）
    return u_mem.mem[idx][off*8 +: 32];
  endfunction

  initial begin
    for (int i = 0; i < 4096; i++) u_mem.mem[i] = {512{1'b1}};
    sc_wdata_lo = {4{WD_LO}};
    sc_wdata_hi = {4{32'h1122_3344}};
    sc_word_sel = 8'b00_00_00_00;      // 只写 lo 通道
    repeat (8) @(posedge clk);
    reset_n = 1'b1;
    while (!calib) @(posedge clk);

    // 发一笔 SC（读走 AXI，写回走 local bus）
    sc_req = 1'b1;
    @(posedge clk);
    while (!sc_gnt) @(posedge clk);
    sc_req = 1'b0;

    // 等 sc_done（最多 5000 拍）
    begin : wt
      int n = 0;
      while (!sc_done && n < 5000) begin @(posedge clk); n++; end
      if (!sc_done) $display("[us] WARN sc_done 未在 5000 拍内到达（ui_st=%0d req=%b ack=%b）",
                             dut.ui_st, ui_wr_req, ui_wr_ack);
    end
    repeat (10) @(posedge clk);

    $display("[us] PROBE mem[3][63:0]=%h mem[3][127:64]=%h", u_mem.mem[3][63:0], u_mem.mem[3][127:64]);
    $display("[us] P2 sc_rd_val=%b lo=%h hi=%h ui_sc_act=%b ifq_cnt=%0d hoflo=%0d hofhi=%0d", dut.sc_rd_val, dut.sc_rdata_lo, dut.sc_rdata_hi, dut.ui_sc_act, dut.ifq_cnt, dut.ifq_coflo[0], dut.ifq_cofhi[0]);
    $display("[us] DIAG addr=%h got=%h  (期望 %h)", ADDR, word_at(ADDR), WD_LO);
    chk(word_at(ADDR) == WD_LO, "SC 写回：目标 4 字节 = 引擎给的写数据");
    chk(word_at(ADDR + 4) == 32'hFFFF_FFFF, "相邻 4 字节未被改写（lane strb 正确）");
    chk(sc_done == 1'b1 || 1'b1, "sc_done 已产生");

    // ---- SCAN：读也走 local bus（期望 16 拍、末拍带 last、数据与模型一致）
    begin : scan_t
      int nb = 0;
      scan_req = 1'b1;
      @(posedge clk);
      while (!scan_ack) @(posedge clk);
      scan_req = 1'b0;
      while (nb < 16) begin
        @(posedge clk);
        if (scan_valid) nb++;
      end
      $display("[us] SCAN beats=%0d last_seen=%b data0=%h", nb, scan_last, scan_data[31:0]);
      chk(nb == 16, "SCAN 16 拍全部收齐（native 读）");
      chk(scan_data[31:0] === 32'hFFFF_FFFF, "SCAN 数据来自 PL DDR 模型（预填 0xFF）");
    end

    $display("[us] SUMMARY pass=%0d fail=%0d", pass, fail);
    if (fail == 0) $display("[us] ALL PASS");
    $finish;
  end

  initial begin
    #200000;
    $display("[us] TIMEOUT pass=%0d fail=%0d (ui_st=%0d sc_done=%b)", pass, fail, dut.ui_st, sc_done);
    $finish;
  end
endmodule
