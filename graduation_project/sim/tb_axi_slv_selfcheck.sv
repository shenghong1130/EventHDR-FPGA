// ============================================================================
//  tb_axi_slv_selfcheck —— axi_slv_ram 的独立自测（不接 DUT）
//
//  目的：把从机模型的每个特性单独验一遍，不掺和主 TB/被验设计。
//  运行：vsim -c -do run_slv.do work.tb_axi_slv_selfcheck
//  输出：[st] Tn <名称> PASS/FAIL，末尾 [st] SUMMARY pass=N fail=M
//
//  用例：T1 复位语义 / T2 ready 独立于 valid / T3 单拍写 /
//        T4 多拍写(8 beat) / T9 窄传输(4B, lane≠0) / T8 读回校验
// ============================================================================
`timescale 1ns / 1ps

module tb_axi_slv_selfcheck;

  logic clk   = 1'b0;
  logic rst_n = 1'b0;
  always #5 clk = ~clk;

  // ---------------- 从机接口 ----------------
  logic [3:0]  awid = '0;   logic [63:0] awaddr = '0;
  logic [7:0]  awlen = '0;  logic [2:0]  awsize = 3'd5;
  logic [1:0]  awburst = 2'b01;
  logic        awvalid = 1'b0, awready;

  logic [255:0] wdata = '0;  logic [31:0] wstrb = '0;
  logic         wlast = 1'b0, wvalid = 1'b0, wready;

  logic [3:0] bid;  logic [1:0] bresp;  logic bvalid;  logic bready = 1'b1;

  logic [3:0]  arid = '0;   logic [63:0] araddr = '0;
  logic [7:0]  arlen = '0;  logic [2:0]  arsize = 3'd5;
  logic [1:0]  arburst = 2'b01;
  logic        arvalid = 1'b0, arready;

  logic [3:0] rid;  logic [255:0] rdata;  logic [1:0] rresp;
  logic       rlast, rvalid, rready = 1'b1;

  logic         m_wr_en;   logic [63:0]  m_wr_addr;
  logic [255:0] m_wr_data; logic [31:0]  m_wr_strb;
  logic [63:0]  m_rd_addr; logic [255:0] m_rd_data;

  // ---------------- 存储器（1 MB 足够做单元测试）----------------
  localparam int MEM_B = 1 << 20;
  logic [7:0] mem [0:MEM_B-1];

  axi_slv_ram #(.DATA_W(256), .ADDR_W(64), .ID_W(4), .STB_W(32), .MAXQ(16)) dut (
    .clk(clk), .reset_n(rst_n),
    .s_awid(awid), .s_awaddr(awaddr), .s_awlen(awlen), .s_awsize(awsize),
    .s_awburst(awburst), .s_awvalid(awvalid), .s_awready(awready),
    .s_wdata(wdata), .s_wstrb(wstrb), .s_wlast(wlast),
    .s_wvalid(wvalid), .s_wready(wready),
    .s_bid(bid), .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
    .s_arid(arid), .s_araddr(araddr), .s_arlen(arlen), .s_arsize(arsize),
    .s_arburst(arburst), .s_arvalid(arvalid), .s_arready(arready),
    .s_rid(rid), .s_rdata(rdata), .s_rresp(rresp), .s_rlast(rlast),
    .s_rvalid(rvalid), .s_rready(rready),
    .mem_wr_en(m_wr_en), .mem_wr_addr(m_wr_addr),
    .mem_wr_data(m_wr_data), .mem_wr_strb(m_wr_strb),
    .mem_rd_addr(m_rd_addr), .mem_rd_data(m_rd_data)
  );

  always @(posedge clk) if (m_wr_en)
    for (int i = 0; i < 32; i++) if (m_wr_strb[i]) mem[m_wr_addr[19:0] + i] <= m_wr_data[i*8 +: 8];
  always_comb for (int i = 0; i < 32; i++) m_rd_data[i*8 +: 8] = mem[m_rd_addr[19:0] + i];

  // ---------------- 记分 ----------------
  int pass = 0, fail = 0;
  task automatic ck(input string name, input bit ok);
    if (ok) begin pass++; $display("[st] %-40s PASS", name); end
    else    begin fail++; $display("[st] %-40s FAIL", name); end
  endtask

  // ---------------- 主端 BFM ----------------
  // 写一笔：addr/len/size；每拍把 (lane_ofs + b) 这个图样放到 lane 处
  task automatic wr(input [63:0] addr, input [7:0] len, input [2:0] size, input [4:0] lane0);
    awaddr = addr; awlen = len; awsize = size; awvalid = 1'b1;
    @(posedge clk);
    while (!awready) @(posedge clk);
    awvalid = 1'b0;
    for (int b = 0; b <= len; b++) begin
      wdata = '0; wstrb = '0;
      for (int k = 0; k < (1 << size); k++) begin              // 只置 1<<size 个字节通道
        if ((lane0 + k) < 32) begin
          wdata[(lane0 + k)*8 +: 8] = 8'h10 + 8'(b*8 + k);
          wstrb[lane0 + k]         = 1'b1;
        end
      end
      wlast  = (b == len);
      wvalid = 1'b1;
      @(posedge clk);
      while (!wready) @(posedge clk);
    end
    wvalid = 1'b0; wlast = 1'b0;
    while (!bvalid) @(posedge clk);
    @(posedge clk);
  endtask

  // 读一笔：返回 beat 数，数据在 rd_q 里
  logic [255:0] rd_q [0:15];
  int           rd_n;
  task automatic rd(input [63:0] addr, input [7:0] len, input [2:0] size);
    rd_n = 0;
    araddr = addr; arlen = len; arsize = size; arvalid = 1'b1;
    @(posedge clk);
    while (!arready) @(posedge clk);
    arvalid = 1'b0;
    while (rd_n <= int'(len)) begin
      if (rvalid) begin
        rd_q[rd_n] = rdata;
        rd_n++;
        if (rlast !== (rd_n == int'(len) + 1)) $display("[st]   !!! RLAST 位置错：第 %0d 拍", rd_n);
      end
      @(posedge clk);
    end
  endtask

  initial begin
    for (int i = 0; i < MEM_B; i++) mem[i] = 8'h00;

    // ---------------- T1 复位语义 ----------------
    rst_n = 1'b0;
    repeat (3) @(posedge clk);
    ck("T1 复位期间 ready/valid 全 0",
       (awready === 1'b0) && (wready === 1'b0) && (arready === 1'b0) &&
       (bvalid === 1'b0) && (rvalid === 1'b0));
    rst_n = 1'b1; @(posedge clk); @(posedge clk);

    // ---------------- T2 ready 独立于 valid ----------------
    awvalid = 0; wvalid = 0; arvalid = 0;
    repeat (2) @(posedge clk);
    ck("T2 ready 不依赖自身 valid", (awready === 1'b1) && (arready === 1'b1));

    // ---------------- T3 单拍写（32B 对齐，lane 0）----------------
    wr(64'h100, 8'd0, 3'd5, 5'd0);
    ck("T3 单拍写：8 字节图样正确", (mem[20'h100] === 8'h10) && (mem[20'h107] === 8'h17));

    // ---------------- T9 窄传输：4B 写在 lane 8（地址 0x1A8）----------------
    wr(64'h1A8, 8'd0, 3'd2, 5'd8);
    ck("T9 窄传输：只写 0x1A8..1AB",
       (mem[20'h1A7] === 8'h00) && (mem[20'h1A8] === 8'h10) &&
       (mem[20'h1AB] === 8'h13) && (mem[20'h1AC] === 8'h00));

    // ---------------- T4 多拍写（8 beat，32B 对齐）----------------
    wr(64'h200, 8'd7, 3'd5, 5'd0);
    ck("T4 多拍写：末拍数据落在 0x20F",
       (mem[20'h200] === 8'h10) && (mem[20'h207] === 8'h17));

    // ---------------- T8 读回（4B，lane 8 @0x1A8）----------------
    rd(64'h1A8, 8'd0, 3'd2);
    ck("T8 读回：lane 8 处数据正确",
       (rd_q[0][8*8 +: 8] === 8'h10) && (rd_q[0][11*8 +: 8] === 8'h13) &&
       (rd_q[0][7*8 +: 8] === 8'h00));

    // ---------------- T10 2-beat 窄写（SC RMW 形态）----------------
    //   A=0x1AC：beat0 落 0x1AC(lane12)、beat1 落 0x1B0(lane16)
    begin
      bit ok;
      for (int i = 0; i < MEM_B; i++) mem[i] = 8'h00;
      awaddr = 64'h1AC; awlen = 8'd1; awsize = 3'd2; awvalid = 1'b1;
      @(posedge clk); while (!awready) @(posedge clk); awvalid = 1'b0;
      // beat0
      wdata = '0; wstrb = '0;
      for (int k = 0; k < 4; k++) begin wdata[(12+k)*8 +: 8] = 8'hA0 + 8'(k); wstrb[12+k] = 1'b1; end
      wlast = 1'b0; wvalid = 1'b1;
      @(posedge clk); while (!wready) @(posedge clk);
      // beat1
      wdata = '0; wstrb = '0;
      for (int k = 0; k < 4; k++) begin wdata[(16+k)*8 +: 8] = 8'hB0 + 8'(k); wstrb[16+k] = 1'b1; end
      wlast = 1'b1; wvalid = 1'b1;
      @(posedge clk); while (!wready) @(posedge clk);
      wvalid = 1'b0; wlast = 1'b0;
      while (!bvalid) @(posedge clk); @(posedge clk);
      ok = (mem[20'h1AC] === 8'hA0) && (mem[20'h1AF] === 8'hA3) &&
           (mem[20'h1B0] === 8'hB0) && (mem[20'h1B3] === 8'hB3);
      ck("T10 2-beat 窄写分落两处", ok);
      if (!ok)
        $display("[st]   got: %h %h %h %h | %h %h %h %h  (expect A0 A1 A2 A3 | B0 B1 B2 B3)",
                 mem[20'h1AC], mem[20'h1AD], mem[20'h1AE], mem[20'h1AF],
                 mem[20'h1B0], mem[20'h1B1], mem[20'h1B2], mem[20'h1B3]);
    end

    $display("[st] SUMMARY pass=%0d fail=%0d", pass, fail);
    $finish;
  end

endmodule
