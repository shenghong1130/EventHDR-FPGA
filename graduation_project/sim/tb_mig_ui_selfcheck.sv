// ============================================================================
// tb_mig_ui_selfcheck —— axi4_to_mig_ui 桥 + ui_slv_ddr 的隔离自检
//
//   覆盖本工程实际用到的 AXI 形态：
//     T1  32 B 单拍写 -> 32 B 单拍读（行内偏移，验证 mask 写与行内取数）
//     T2  4 KB 写（128 拍，清零形态）-> 4 KB 读
//     T3  8 拍读且**跨 512 B 行**（行内偏移 12 拍起）
//     T4  32 B 写在行首/行尾边界
//   判据：读回数据与"按地址计算的期望值"逐字节一致；UI 模型自身 MODEL OK。
// ============================================================================
`timescale 1ns/1ps

module tb_mig_ui_selfcheck;

  localparam int AXI_DW = 256;
  localparam int AB     = AXI_DW/8;        // 32
  localparam int MEMB   = 1 << 20;         // 1 MB 影子存储

  logic clk = 1'b0;
  logic reset_n = 1'b0;
  always #5 clk = ~clk;                     // 100 MHz

  // ---------------- AXI 主侧（TB 驱动）
  logic [63:0]  awaddr = '0;
  logic [7:0]   awlen  = '0;
  logic         awvalid= 1'b0;
  logic         awready;
  logic [AXI_DW-1:0] wdata = '0;
  logic [AB-1:0]     wstrb = '1;
  logic         wlast  = 1'b0;
  logic         wvalid = 1'b0;
  logic         wready;
  logic [1:0]   bresp;
  logic         bvalid, bready = 1'b0;
  logic [63:0]  araddr = '0;
  logic [7:0]   arlen  = '0;
  logic         arvalid= 1'b0;
  logic         arready;
  logic [AXI_DW-1:0] rdata;
  logic [1:0]   rresp;
  logic         rlast, rvalid, rready = 1'b0;

  // ---------------- UI 侧
  logic [28:0]       ui_addr;
  logic [2:0]        ui_cmd;
  logic              ui_en, ui_rdy;
  logic [511:0]      ui_wdf_data;
  logic              ui_wdf_wren, ui_wdf_end, ui_wdf_rdy;
  logic [63:0]       ui_wdf_mask;
  logic [511:0]      ui_rd_data;
  logic              ui_rd_data_end, ui_rd_data_valid;
  logic              ui_calib;

  axi4_to_mig_ui #(.ADDR_W(64), .AXI_DW(AXI_DW), .UI_DW(512), .UI_AW(29)) dut (
    .clk(clk), .reset_n(reset_n),
    .s_awaddr(awaddr), .s_awlen(awlen), .s_awsize(3'd5), .s_awvalid(awvalid), .s_awready(awready),
    .s_wdata(wdata), .s_wstrb(wstrb), .s_wlast(wlast), .s_wvalid(wvalid), .s_wready(wready),
    .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
    .s_araddr(araddr), .s_arlen(arlen), .s_arsize(3'd5), .s_arvalid(arvalid), .s_arready(arready),
    .s_rdata(rdata), .s_rresp(rresp), .s_rlast(rlast), .s_rvalid(rvalid), .s_rready(rready),
    .app_addr(ui_addr), .app_cmd(ui_cmd), .app_en(ui_en), .app_rdy(ui_rdy),
    .app_wdf_data(ui_wdf_data), .app_wdf_wren(ui_wdf_wren), .app_wdf_end(ui_wdf_end),
    .app_wdf_mask(ui_wdf_mask), .app_wdf_rdy(ui_wdf_rdy),
    .app_rd_data(ui_rd_data), .app_rd_data_end(ui_rd_data_end), .app_rd_data_valid(ui_rd_data_valid),
    .init_calib_complete(ui_calib)
  );

  ui_slv_ddr #(.UI_DW(512), .ADDR_W(29), .MEM_KB(1024)) u_slv (
    .ui_clk(clk), .ui_rst(reset_n === 1'b0),
    .app_addr(ui_addr), .app_cmd(ui_cmd), .app_en(ui_en), .app_rdy(ui_rdy),
    .app_wdf_data(ui_wdf_data), .app_wdf_wren(ui_wdf_wren), .app_wdf_end(ui_wdf_end),
    .app_wdf_mask(ui_wdf_mask), .app_wdf_rdy(ui_wdf_rdy),
    .app_rd_data(ui_rd_data), .app_rd_data_end(ui_rd_data_end),
    .app_rd_data_valid(ui_rd_data_valid),
    .init_calib_complete(ui_calib)
  );

  // ---------------- 影子存储（按地址算期望字节，不依赖写顺序）
  function automatic logic [7:0] exp_b(input longint unsigned a);
    exp_b = 8'((a * 37 + 11) & 8'hFF);
  endfunction

  int pass = 0, fail = 0;
  task automatic chk(input bit ok, input string msg);
    if (ok) begin pass++; $display("[sc] PASS %s", msg); end
    else begin fail++; $display("[sc] FAIL %s", msg); end
  endtask

  // ---------------- 32 B 拍数据：第 k 字节 = exp_b(addr + k)
  function automatic logic [AXI_DW-1:0] beat_data(input longint unsigned a);
    logic [AXI_DW-1:0] d;
    d = '0;
    for (int k = 0; k < AB; k++) d[k*8 +: 8] = exp_b(a + longint'(k));
    return d;
  endfunction

  // ---------------- AXI 写：beats 个 32 B 拍
  task automatic axiw(input longint unsigned a, input int beats);
    int i;
    awaddr  = 64'(a);
    awlen   = 8'(beats-1);
    awvalid = 1'b1;
    while (!awready) @(posedge clk);
    @(posedge clk);
    awvalid = 1'b0;
    for (i = 0; i < beats; i++) begin
      wdata  = beat_data(a + longint'(i*AB));
      wstrb  = '1;
      wlast  = (i == beats-1);
      wvalid = 1'b1;
      while (!wready) @(posedge clk);
      @(posedge clk);
      wvalid = 1'b0;
    end
    bready = 1'b1;
    while (!bvalid) @(posedge clk);
    @(posedge clk);
    bready = 1'b0;
  endtask

  // ---------------- AXI 读：beats 个 32 B 拍，逐拍比对
  task automatic axir(input longint unsigned a, input int beats, output int bad);
    int i, got;
    logic [AXI_DW-1:0] expd;
    bad = 0;
    araddr  = 64'(a);
    arlen   = 8'(beats-1);
    arvalid = 1'b1;
    while (!arready) @(posedge clk);
    @(posedge clk);
    arvalid = 1'b0;
    rready  = 1'b1;
    got = 0;
    while (got < beats) begin
      @(posedge clk);
      if (rvalid) begin
        expd = beat_data(a + longint'(got*AB));
        if (rdata !== expd) begin
          bad++;
          if (bad <= 3) $display("[sc]   beat%0d @%h mismatch", got, a + longint'(got*AB));
        end
        got++;
      end
    end
    rready = 1'b0;
    repeat (4) @(posedge clk);
  endtask

  // ---------------- 主流程
  int bad;
  initial begin
    repeat (8) @(posedge clk);
    reset_n = 1'b1;
    while (!ui_calib) @(posedge clk);
    $display("[sc] calib done @%0t", $time);

    // T1：32 B 单拍写 -> 读（行内偏移 3 拍 = 96 B）
    axiw(64'h0000_0060, 1);
    axir(64'h0000_0060, 1, bad);
    chk(bad == 0, $sformatf("T1 32B 单拍写后读回一致（错 %0d）", bad));

    // T4：行首 / 行尾边界
    axiw(64'h0000_0200, 1);                       // 行首（512 B 对齐）
    axir(64'h0000_0200, 1, bad);
    chk(bad == 0, $sformatf("T4a 行首 32B 一致（错 %0d）", bad));
    axiw(64'h0000_03E0, 1);                       // 行内最后一拍
    axir(64'h0000_03E0, 1, bad);
    chk(bad == 0, $sformatf("T4b 行尾 32B 一致（错 %0d）", bad));

    // T2：4 KB（128 拍）写后读
    axiw(64'h0000_4000, 128);
    axir(64'h0000_4000, 128, bad);
    chk(bad == 0, $sformatf("T2 4KB(128拍) 写后读一致（错 %0d）", bad));

    // T3：8 拍读且跨 512 B 行（起始行内偏移 12 拍 = 384 B）
    axiw(64'h0000_8180, 8);
    axir(64'h0000_8180, 8, bad);
    chk(bad == 0, $sformatf("T3 跨行 8 拍读一致（错 %0d）", bad));

    $display("[sc] SUMMARY pass=%0d fail=%0d", pass, fail);
    if (fail == 0) $display("[sc] ALL PASS");
    $finish;
  end

  initial begin
    #2_000_000;
    $display("[sc] TIMEOUT pass=%0d fail=%0d", pass, fail);
    $finish;
  end

endmodule
