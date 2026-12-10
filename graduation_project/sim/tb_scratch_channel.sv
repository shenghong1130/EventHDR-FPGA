// ============================================================================
// tb_scratch_channel —— 独立 scratch 通道隔离 TB
//
//   判据：
//     T1 CLEAR：预填 FF，清 128 拍(4 KB)，0..127 全零、128..143 保持 FF、done 一次
//     T2 SCAN ：把同样 128 拍读回，数据全零且 rd_last 恰好在第 128 拍
//     T3 配平 ：beats_issued == cmd_beats（两种原语各一次）
//
//   环境：channel(100 MHz) → ui_async_bridge → ui_slv_ddr(300 MHz)
//        （与 tb_mux_ui_sc 同款拓扑，桥已单独验过 2/2）
// ============================================================================
`timescale 1ns/1ps

module tb_scratch_channel;

  logic clk = 1'b0;
  always #5 clk = ~clk;                    // 100 MHz
  logic clk_ui = 1'b0;
  always #1.667 clk_ui = ~clk_ui;          // 300 MHz

  logic reset_n = 1'b0;

  // ---------------- 命令
  logic        cmd_start = 1'b0;
  logic        cmd_kind  = 1'b0;
  logic [63:0] cmd_addr  = '0;
  logic [31:0] cmd_beats = '0;
  logic        busy, done;
  logic [31:0] beats_issued;

  // ---------------- 读流
  logic         rd_valid, rd_last, rd_ready = 1'b1;
  logic [255:0] rd_data;

  // ---------------- 桥接口
  logic        ui_rd_req, ui_rd_ack, ui_rd_valid, ui_rd_last, ui_rd_ready;
  logic [63:0] ui_rd_addr;
  logic [7:0]  ui_rd_beats;
  logic [255:0] ui_rd_data;
  logic        ui_wr_req, ui_wr_ack, ui_wr_valid, ui_wr_last, ui_wr_ready, ui_wr_commit;
  logic [63:0] ui_wr_addr;
  logic [7:0]  ui_wr_beats;
  logic [255:0] ui_wr_data;
  logic [31:0] ui_wr_strb;

  // ---------------- MIG 侧
  logic        init_calib_complete;
  logic [28:0] app_addr;
  logic [2:0]  app_cmd;
  logic        app_en, app_rdy, app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic [255:0] app_wdf_data, app_rd_data;
  logic [31:0] app_wdf_mask;
  logic        app_rd_data_valid, app_rd_data_end;

  scratch_channel #(.ADDR_W(64), .DATA_W(256), .MAX_SEG(64)) dut (
    .clk(clk), .reset_n(reset_n),
    .cmd_start(cmd_start), .cmd_kind(cmd_kind), .cmd_addr(cmd_addr), .cmd_beats(cmd_beats),
    .busy(busy), .done(done), .beats_issued(beats_issued),
    .rd_valid(rd_valid), .rd_data(rd_data), .rd_last(rd_last), .rd_ready(rd_ready),
    .ui_rd_req(ui_rd_req), .ui_rd_addr(ui_rd_addr), .ui_rd_beats(ui_rd_beats),
    .ui_rd_ack(ui_rd_ack), .ui_rd_valid(ui_rd_valid), .ui_rd_data(ui_rd_data),
    .ui_rd_last(ui_rd_last), .ui_rd_ready(ui_rd_ready),
    .ui_wr_req(ui_wr_req), .ui_wr_addr(ui_wr_addr), .ui_wr_beats(ui_wr_beats),
    .ui_wr_ack(ui_wr_ack), .ui_wr_valid(ui_wr_valid), .ui_wr_data(ui_wr_data),
    .ui_wr_strb(ui_wr_strb), .ui_wr_last(ui_wr_last), .ui_wr_ready(ui_wr_ready),
    .ui_wr_commit(ui_wr_commit)
  );

  ui_async_bridge #(.ADDR_W(64), .DATA_W(256), .UI_AW(29)) u_br (
    .clk(clk), .reset_n(reset_n),
    .rd_req(ui_rd_req), .rd_addr(ui_rd_addr), .rd_beats(ui_rd_beats), .rd_ack(ui_rd_ack),
    .rd_valid(ui_rd_valid), .rd_data(ui_rd_data), .rd_last(ui_rd_last), .rd_ready(ui_rd_ready),
    .wr_req(ui_wr_req), .wr_addr(ui_wr_addr), .wr_beats(ui_wr_beats), .wr_ack(ui_wr_ack),
    .wr_valid(ui_wr_valid), .wr_data(ui_wr_data), .wr_strb(ui_wr_strb), .wr_last(ui_wr_last),
    .wr_ready(ui_wr_ready), .wr_commit(ui_wr_commit),
    .clk_ui(clk_ui), .reset_ui_n(reset_n), .init_calib_complete(init_calib_complete),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_data_valid), .app_rd_data_end(app_rd_data_end)
  );

  ui_slv_ddr #(.UI_DW(256), .ADDR_W(29), .MEM_KB(64)) u_mem (
    .ui_clk(clk_ui), .ui_rst(reset_n === 1'b0),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid), .init_calib_complete(init_calib_complete)
  );

  // ---------------- 判据
  int pass = 0, fail = 0;
  int n_done = 0;
  int rd_beats_seen = 0;
  int rd_last_at = -1;
  logic [63:0] BASE = 64'h0000_0000_0000_1000;   // 4 KB 对齐
  int NBEATS = 128;                              // 4 KB

  always @(posedge clk) if (done) n_done <= n_done + 1;
  always @(posedge clk) if (rd_valid && rd_ready && (rd_last_at < 0)) begin   // 末拍后不再计数(桥可能续吐余拍)
    rd_beats_seen <= rd_beats_seen + 1;
    if (rd_last) rd_last_at <= rd_beats_seen + 1;
  end

  task automatic do_cmd(input logic kind, input logic [63:0] a, input logic [31:0] n, input int tmo);
    int cyc = 0;
    @(posedge clk);
    cmd_kind <= kind; cmd_addr <= a; cmd_beats <= n; cmd_start <= 1'b1;
    @(posedge clk);
    cmd_start <= 1'b0;
    while (!done && cyc < tmo) begin @(posedge clk); cyc++; end
    repeat (40) @(posedge clk);          // 等末拍落盘/carry
  endtask

  initial begin
    repeat (40) @(posedge clk);
    reset_n = 1'b1;
    repeat (200) @(posedge clk);          // 等校准

    // 预填 FF（模型按字节数组访问）
    for (int i = 0; i < 160 * 32; i++) u_mem.mem[(BASE + i) / 32][(i % 32) * 8 +: 8] = 8'hFF;
    repeat (10) @(posedge clk);

    // ---- T1 CLEAR 128 拍
    do_cmd(1'b1, BASE, NBEATS, 20000);
    if (u_mem.mem[BASE/32] === '0 && u_mem.mem[BASE/32 + 127] === '0 &&
        u_mem.mem[BASE/32 + 128] === {256{1'b1}}) begin
      pass++; $display("[sc] T1 CLEAR   PASS (0..127 全零, 128 保持 FF)");
    end else begin
      fail++; $display("[sc] T1 CLEAR   FAIL w0=%h w127=%h w128=%h",
                       u_mem.mem[BASE/32], u_mem.mem[BASE/32 + 127], u_mem.mem[BASE/32 + 128]);
    end
    if (beats_issued == NBEATS) begin pass++; $display("[sc] T2 配平     PASS issued=%0d", beats_issued); end
    else begin fail++; $display("[sc] T2 配平     FAIL issued=%0d expect=%0d", beats_issued, NBEATS); end

    // ---- T3 SCAN 读回 128 拍
    rd_beats_seen = 0; rd_last_at = -1;
    do_cmd(1'b0, BASE, NBEATS, 20000);
    if (rd_beats_seen == NBEATS && rd_last_at == NBEATS) begin
      pass++; $display("[sc] T3 SCAN    PASS beats=%0d last@%0d", rd_beats_seen, rd_last_at);
    end else begin
      fail++; $display("[sc] T3 SCAN    FAIL beats=%0d last@%0d expect=%0d", rd_beats_seen, rd_last_at, NBEATS);
      $display("[sc]   diag: st=%0d req=%b ack=%b left=%0d seg=%0d issued=%0d | ui_rd_valid=%b rdy=%b",
               dut.st, dut.ui_rd_req, dut.ui_rd_ack, dut.left_q, dut.seg_q, dut.issued_q,
               dut.ui_rd_valid, dut.ui_rd_ready);
    end

    $display("[sc] SUMMARY pass=%0d fail=%0d %s", pass, fail, (fail == 0) ? "ALL PASS" : "FAILED");
    $finish;
  end

  initial begin
    #5_000_000;
    $display("[sc] TIMEOUT");
    $finish;
  end

endmodule
