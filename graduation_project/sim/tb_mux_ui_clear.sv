// ============================================================================
// tb_mux_ui_clear —— WP5 第 A 步隔离验证：CLEAR 经 **MIG local bus** 写入 PL DDR
//
//   组成：axi_master_mux_multi(USE_NATIVE_PL=1) → mig_ui_master → ui_slv_ddr
//   用例：先把模型存储填 0xFF，再发一笔 4KB 清零（out_wr_zero=1, beats=128），
//        等 out_wr_done，然后检查 [base, base+4KB) 全 0，且 4KB 之后仍为 0xFF（无越界写）。
//   判据：CLR-DATA 全零 + CLR-GUARD 未被改 + 模型 MODEL OK
// ============================================================================
`timescale 1ns/1ps

module tb_mux_ui_clear;
  localparam int DATA_W = 256;
  localparam int AB     = DATA_W/8;      // 32 B
  localparam int NBEAT  = 128;           // 4 KB
  localparam longint unsigned BASE = 64'h0;

  logic clk = 1'b0, reset_n = 1'b0;
  always #5 clk = ~clk;

  // ---- mux 的请求/响应
  logic out_wr_req = 1'b0, out_wr_gnt, out_wr_done;
  logic [63:0] out_wr_addr = '0;
  logic [DATA_W-1:0] out_wr_data = '0;
  logic [AB-1:0] out_wr_strb = '1;
  logic [7:0] out_wr_beats = 8'd1;
  logic out_wr_zero = 1'b0;

  // ---- mux 的 AXI 主口（本用例不应有事务，全部给 0/就绪）
  logic [5:0] m_awid, m_bid, m_arid, m_rid;
  logic [63:0] m_awaddr, m_araddr;
  logic [7:0] m_awlen, m_arlen;
  logic [2:0] m_awsize, m_arsize;
  logic [1:0] m_awburst, m_arburst;
  logic m_awvalid, m_wlast, m_wvalid, m_bready, m_arvalid, m_rready;
  logic [DATA_W-1:0] m_wdata, m_rdata;
  logic [AB-1:0] m_wstrb;
  logic [1:0] m_bresp, m_rresp;
  logic m_rlast, m_rvalid;
  logic [31:0] outstanding_cnt, axi_err_sub, axi_err_meta;
  logic [3:0]  axi_err_code;
  logic [63:0] axi_err_addr;
  logic [2:0]  axi_err_info;
  logic [255:0] axi_err_log;

  // ---- native 接口
  logic ui_rd_req, ui_rd_ack = 1'b0, ui_rd_valid = 1'b0, ui_rd_last = 1'b0, ui_rd_ready;
  logic [63:0] ui_rd_addr;
  logic [7:0]  ui_rd_beats;
  logic [DATA_W-1:0] ui_rd_data = '0;
  logic ui_wr_req, ui_wr_valid, ui_wr_ack, ui_wr_ready, ui_wr_commit, ui_wr_last;
  logic [63:0] ui_wr_addr;
  logic [7:0]  ui_wr_beats;
  logic [DATA_W-1:0]   ui_wr_data;
  logic [AB-1:0]       ui_wr_strb;

  axi_master_mux_multi #(.USE_NATIVE_PL(1'b1)) dut (
    .clk(clk), .reset_n(reset_n),
    .ev_rd_req(1'b0), .ev_rd_ack(), .ev_rd_addr(64'h0), .ev_rd_beats(32'd0),
    .ev_rd_data(), .ev_rd_valid(), .ev_rd_last(), .ev_rd_ready(1'b0),
    .sc_req(1'b0), .sc_req_tag(2'd0), .sc_addr(64'h0), .sc_wdata_lo('0), .sc_wdata_hi('0),
    .sc_word_sel(2'd0), .sc_rdata_lo(), .sc_rdata_hi(), .sc_rd_val(), .sc_done(), .sc_gnt(),
    .sc_rd_val_tag(), .sc_done_tag(),
    .scan_rd_req(1'b0), .scan_rd_ack(), .scan_rd_addr(64'h0), .scan_rd_beats(32'd0),
    .scan_rd_data(), .scan_rd_valid(), .scan_rd_last(),
    .aps_rd_req(1'b0), .aps_rd_addr(64'h0), .aps_rd_bytes(16'd0),
    .aps_rd_data(), .aps_rd_valid(), .aps_rd_last(),
    .out_wr_req(out_wr_req), .out_wr_addr(out_wr_addr), .out_wr_data(out_wr_data),
    .out_wr_strb(out_wr_strb), .out_wr_beats(out_wr_beats), .out_wr_zero(out_wr_zero),
    .out_wr_gnt(out_wr_gnt), .out_wr_done(out_wr_done),
    .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen), .m_axi_awsize(m_awsize),
    .m_axi_awburst(m_awburst), .m_axi_awvalid(m_awvalid), .m_axi_awready(1'b0),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
    .m_axi_wvalid(m_wvalid), .m_axi_wready(1'b0),
    .m_axi_bid(m_bid), .m_axi_bresp(2'b00), .m_axi_bvalid(1'b0), .m_axi_bready(m_bready),
    .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen), .m_axi_arsize(m_arsize),
    .m_axi_arburst(m_arburst), .m_axi_arvalid(m_arvalid), .m_axi_arready(1'b0),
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

  // ---- 原生引擎 + PL DDR 行为模型
  logic [28:0] app_addr; logic [2:0] app_cmd; logic app_en, app_rdy;
  logic [511:0] app_wdf_data, app_rd_data;
  logic app_wdf_wren, app_wdf_end, app_wdf_rdy, app_rd_data_end, app_rd_data_valid, calib;
  logic [63:0] app_wdf_mask;

  mig_ui_master #(.ADDR_W(64), .BEAT_B(AB), .UI_DW(256), .UI_AW(29)) u_eng (
    .clk(clk), .reset_n(reset_n),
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
    .ui_clk(clk), .ui_rst(reset_n === 1'b0),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid), .init_calib_complete(calib)
  );

  int pass = 0, fail = 0;
  task automatic chk(input bit ok, input string m);
    if (ok) begin pass++; $display("[uc] PASS %s", m); end
    else    begin fail++; $display("[uc] FAIL %s", m); end
  endtask

  // 探针：最后一行落盘前，打印引擎侧 wr_strb[14]/wr_strb[15] 与将要发出的 mask
  always @(posedge clk) begin
    if (u_eng.app_wdf_wren && u_eng.app_wdf_rdy && (u_eng.w_rem == 4'd7))
      $display("[uc] LASTW wstr14=%h wstr15=%h mask60_63=%h",
               u_eng.wr_strb[14], u_eng.wr_strb[15], u_eng.app_wdf_mask[63:32]);
  end

  // 4KB = 128 个 UI 字（每字 256b = 32B）
  localparam logic [255:0] FF_WORD = '1;      // ★必须与 mem 位宽一致：写 {512{1'b1}} 会零扩展到 512 位 ⇒ 永不相等
  function automatic bit words_all_zero(input int w0, input int n);
    for (int i = 0; i < n; i++) if (u_mem.mem[w0+i] !== '0) return 1'b0;
    return 1'b1;
  endfunction
  function automatic bit words_all_ff(input int w0, input int n);
    for (int i = 0; i < n; i++) if (u_mem.mem[w0+i] !== FF_WORD) return 1'b0;
    return 1'b1;
  endfunction

  initial begin
    // 预填 0xFF（整个 256KB）
    #100; for (int i = 0; i < 4096; i++) u_mem.mem[i] = {256{1'b1}};   // ★延后 100ns: 避免与模型开机的'全 0'初始化在时间 0 竞争
    repeat (8) @(posedge clk);
    reset_n = 1'b1;
    while (!calib) @(posedge clk);
    $display("[uc] calib done");

    // 4KB 清零：base=0, beats=128
    out_wr_addr  = BASE;
    // ★out_wr_beats 是**总拍数**（mux 内部才做 -1 变成 AWLEN/beats-1）。
    //   之前误传 NBEAT-1=127 ⇒ 只发 127 拍 ⇒ 最后一行少 1 拍（32 字节）没写。
    out_wr_beats = 8'(NBEAT);
    out_wr_zero  = 1'b1;
    out_wr_req   = 1'b1;
    while (!out_wr_done) @(posedge clk);
    out_wr_req   = 1'b0;
    // ★out_wr_done 在命令受理时就置起，末拍数据可能还在桥上 → 必须等它落盘再统计，
    //   否则模型侧 SUMMARY 会报 wdf_beat=130 (expect 131)（少算在飞最后一拍）。
    repeat (64) @(posedge clk);

    // 诊断：统计前 4KB 里仍非零的字，便于定位漏写的行
    begin : diag
      int nz = 0; int first = -1; int last = -1;
      for (int i = 0; i < 64; i++) begin
        if (u_mem.mem[i] !== '0) begin
          nz++; if (first < 0) first = i; last = i;
        end
      end
      $display("[uc] DIAG nonzero_words=%0d first=%0d last=%0d  (cmd_wr见模型 SUMMARY)", nz, first, last);
    end

    chk(words_all_zero(0, 128), "CLR-DATA 前 4KB 全零（经 local bus 写入）");
    chk(words_all_ff(128, 16),  "CLR-GUARD 4KB 之后未被改写（无越界）");

    $display("[uc] SUMMARY pass=%0d fail=%0d", pass, fail);
    if (fail == 0) $display("[uc] ALL PASS");
    $finish;
  end

  initial begin
    #500000;
    $display("[uc] TIMEOUT pass=%0d fail=%0d  (ui_st=%0d wr_req=%b ack=%b valid=%b rdy=%b cmt=%b)",
             pass, fail, dut.ui_st, ui_wr_req, ui_wr_ack, ui_wr_valid, ui_wr_ready, ui_wr_commit);
    $finish;
  end
endmodule
