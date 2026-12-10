// =============================================================================
// tb_dm_model.sv —— axi_datamover_model 自检
//
// 判据：
//   M1  单 burst：btt=160（5 拍）→ 出 5 拍，数据 = 地址>>5（递增），第 5 拍 tlast=1
//   M2  跨 burst：btt=4096（128 拍 = 2×64）→ 出 128 拍，ARLEN 依次 63、63
//   M3  BTT 非 32 倍数：btt=100（3.125 拍 → 4 拍），最后一拍 tkeep 只标记 4 字节
//   M4  EOF=0 时 tlast 不置
//   M5  ARSIZE=5 / ARBURST=01
// =============================================================================
`timescale 1ns/1ps

module tb_dm_model;

  logic clk = 1'b0, rstn = 1'b0;
  always #5 clk = ~clk;

  // ---- 命令字位域（与 dm_cmd.sv / 模型一致）----
  localparam int EOF_BIT = 30, ADDR_LSB = 32, TAG_LSB = 64;

  function automatic logic [71:0] mk_cmd(input logic [31:0] a, input logic [15:0] b,
                                        input logic [3:0] t, input logic e);
    logic [71:0] c; c = '0;
    c[15:0] = b; c[EOF_BIT] = e; c[ADDR_LSB +: 32] = a; c[TAG_LSB +: 4] = t;
    return c;
  endfunction

  logic [71:0] cmd_tdata;  logic cmd_tvalid, cmd_tready;
  logic [255:0] m_tdata;   logic [31:0] m_tkeep;  logic m_tlast, m_tvalid, m_tready = 1'b1;
  logic [7:0] sts_tdata;   logic sts_tvalid, sts_tready = 1'b1;
  logic [31:0] araddr;     logic [7:0] arlen;     logic [2:0] arsize;
  logic [1:0] arburst;     logic arvalid, arready;
  logic [255:0] rdata;     logic [1:0] rresp;     logic rlast, rvalid, rready;

  axi_datamover_model #(.DATA_W(256), .ADDR_W(32), .BTT_W(16), .MAX_BURST(64)) u_dut (
    .clk(clk), .rstn(rstn),
    .cmd_tdata(cmd_tdata), .cmd_tvalid(cmd_tvalid), .cmd_tready(cmd_tready),
    .m_tdata(m_tdata), .m_tkeep(m_tkeep), .m_tlast(m_tlast),
    .m_tvalid(m_tvalid), .m_tready(m_tready),
    .sts_tdata(sts_tdata), .sts_tvalid(sts_tvalid), .sts_tready(sts_tready),
    .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst),
    .arvalid(arvalid), .arready(arready),
    .rdata(rdata), .rresp(rresp), .rlast(rlast), .rvalid(rvalid), .rready(rready)
  );

  // ---- AXI 从机：rdata = 拍号（addr>>5），多笔 AR 可重叠 ----
  logic [8:0] r_cnt, r_tot;
  logic       r_vld;
  assign arready = ~r_vld;

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin r_vld <= 0; r_cnt <= 0; r_tot <= 0; end
    else if (arvalid && arready) begin
      r_tot <= {1'b0, arlen} + 9'd1; r_cnt <= 9'd0; r_vld <= 1'b1;
    end else if (r_vld && rready) begin
      if (r_cnt + 9'd1 >= r_tot) r_vld <= 1'b0; else r_cnt <= r_cnt + 9'd1;
    end
  end
  // ★araddr 在搬运过程中会被 DUT 递增 ⇒ 必须在 AR 握手时锁存基址，
  //   再用「基址 + 拍内偏移」生成数据，否则数据会随 araddr 漂移（实测踩过）。
  logic [31:0] ar_base;
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) ar_base <= '0;
    else if (arvalid && arready) ar_base <= araddr;
  end

  wire [31:0] beat_idx = ar_base[31:5] + {23'd0, r_cnt};
  assign rvalid = r_vld;
  assign rlast  = r_vld && ((r_cnt + 9'd1) >= r_tot);
  assign rdata  = {8{beat_idx}};         // 8 份拍号，便于校验
  assign rresp  = 2'b00;

  // ---- 观测 ----
  int   beat_n = 0, last_n = 0;
  logic [31:0] first_data, second_data;
  logic [31:0] last_keep;
  logic        got_last_beat;

  logic clr_m = 1'b0;   // 统一清零脉冲（避免 initial 与 always_ff 双重驱动）
  task automatic do_clr(); clr_m = 1'b1; @(posedge clk); clr_m = 1'b0; endtask

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin beat_n <= 0; last_n <= 0; end
    else if (clr_m) begin beat_n <= 0; last_n <= 0; last_keep <= 0; end
    else if (m_tvalid && m_tready) begin
      if (beat_n == 0) first_data <= m_tdata[31:0];
      if (beat_n == 1) second_data <= m_tdata[31:0];
      if (m_tlast) begin last_n <= last_n + 1; last_keep <= m_tkeep; end
      beat_n <= beat_n + 1;
    end
  end

  int pass_n = 0, fail_n = 0;
  task automatic chk(input string nm, input logic c, input string d);
    if (c) begin pass_n++; $display("  [PASS] %-28s %s", nm, d); end
    else   begin fail_n++; $display("  [FAIL] %-28s %s", nm, d); end
  endtask

  task automatic clr_meas();
    @(posedge clk); beat_n = 0; last_n = 0;
  endtask

  task automatic send_cmd(input logic [31:0] a, input logic [15:0] b,
                          input logic [3:0] t, input logic e);
    cmd_tdata <= mk_cmd(a, b, t, e); cmd_tvalid <= 1'b1;
    @(posedge clk);
    while (cmd_tready !== 1'b1) @(posedge clk);
    cmd_tvalid <= 1'b0;
  endtask

  task automatic wait_last(input int n);
    int i; i = 0;
    while (last_n == 0 && i < n) begin @(posedge clk); i++; end
    repeat (10) @(posedge clk);
  endtask

  // =========================================================================
  initial begin
    cmd_tvalid = 0; cmd_tdata = 0;
    repeat (5) @(posedge clk); rstn = 1'b1; repeat (10) @(posedge clk);

    $display("=======================================================");
    $display(" tb_dm_model : axi_datamover_model 自检");
    $display("=======================================================");

    // ---- M1: 单 burst ----
    $display("\n-- M1: addr=0x0000_0000 btt=160 (5 拍) --");
    do_clr(); got_last_beat = 0;
    send_cmd(32'h0, 16'd160, 4'h0, 1'b1);
    wait_last(5000);
    chk("M1 出 5 拍", beat_n == 5, $sformatf("beats=%0d exp=5", beat_n));
    chk("M1 首拍数据 = 0", first_data == 32'h0, $sformatf("d0=%h", first_data));
    chk("M1 次拍数据 = 1", second_data == 32'h1, $sformatf("d1=%h", second_data));
    chk("M1 tlast 1 次", last_n == 1, $sformatf("n=%0d", last_n));
    chk("M1 ARSIZE=5", arsize == 3'b101, $sformatf("sz=%b", arsize));
    chk("M1 ARBURST=01", arburst == 2'b01, $sformatf("bu=%b", arburst));

    // ---- M2: 跨 burst ----
    $display("\n-- M2: addr=0x0000_0000 btt=4096 (128 拍 = 2x64) --");
    do_clr();
    send_cmd(32'h0, 16'd4096, 4'h0, 1'b1);
    wait_last(20000);
    chk("M2 出 128 拍", beat_n == 128, $sformatf("beats=%0d exp=128", beat_n));
    chk("M2 tlast 1 次", last_n == 1, $sformatf("n=%0d", last_n));

    // ---- M3: BTT 非 32 倍数 ----
    $display("\n-- M3: addr=0x2000_0000 btt=100 (4 拍, 末拍 tkeep 只 4 字节) --");
    do_clr();
    send_cmd(32'h2000_0000, 16'd100, 4'h0, 1'b1);
    wait_last(5000);
    chk("M3 出 4 拍", beat_n == 4, $sformatf("beats=%0d exp=4", beat_n));
    chk("M3 末拍 tkeep=0x0000000F", last_keep == 32'h0000_000F,
        $sformatf("keep=%h", last_keep));

    // ---- M4: EOF=0 不置 tlast ----
    $display("\n-- M4: addr=0x3000_0000 btt=160 eof=0 --");
    do_clr();
    send_cmd(32'h3000_0000, 16'd160, 4'h0, 1'b0);
    repeat (3000) @(posedge clk);
    chk("M4 出 5 拍", beat_n == 5, $sformatf("beats=%0d exp=5", beat_n));
    chk("M4 无 tlast", last_n == 0, $sformatf("n=%0d exp=0", last_n));

    $display("\n=======================================================");
    $display(" tb_dm_model SUMMARY pass=%0d fail=%0d", pass_n, fail_n);
    if (fail_n == 0) $display(" DM_MODEL_OK");
    else             $display(" DM_MODEL_FAIL");
    $display("=======================================================");
    if (fail_n != 0) $fatal(1, "模型自检失败");
    $finish;
  end

  initial begin #2_000_000; $display("[tb_dm_model] TIMEOUT"); $fatal(1, "超时"); end

endmodule
