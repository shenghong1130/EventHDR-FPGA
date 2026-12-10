// ============================================================================
//  tb_smc_3si.sv —— 板级架构仿真（官方从机版）
//    3 路主口 -> 真实 system_axi_smc_data_0 网表 -> **官方 axi_bram_ctrl**
//
//  为什么用 axi_bram_ctrl：
//    手写从机模型容易被怀疑"是模型 bug 而不是 SmartConnect 问题"。
//    官方 IP 行为经过验证，能把两者彻底分开。
//  BRAM 读数据接常量 0（只验证事务完成，不验数据）。
// ============================================================================
`timescale 1ns/1ps
module tb_smc_3si;
  // NREQ 由 +NREQ=<n> 指定（一次编译可跑多组，二分定位）
  int NREQ = 4;
  initial void'($value$plusargs("NREQ=%d", NREQ));

  logic clk = 0, reset_n = 0;
  always #5ns clk = ~clk;

  // ---------------- S00 ----------------
  logic [5:0]  s00_arid = 0;
  logic [63:0] s00_araddr = 0;
  logic [7:0]  s00_arlen = 0;
  logic [2:0]  s00_arsize = 3'd5;
  logic [1:0]  s00_arburst = 2'b01;
  logic        s00_arvalid = 0;
  wire         s00_arready;
  wire  [5:0]  s00_rid;
  wire  [255:0] s00_rdata;
  wire  [1:0]  s00_rresp;
  wire         s00_rlast, s00_rvalid;
  logic        s00_rready = 1;
  logic [5:0]  s00_awid = 0;
  logic [63:0] s00_awaddr = 0;
  logic [7:0]  s00_awlen = 0;
  logic [2:0]  s00_awsize = 3'd5;
  logic [1:0]  s00_awburst = 2'b01;
  logic        s00_awvalid = 0;
  wire         s00_awready;
  logic [255:0] s00_wdata = 0;
  logic [31:0]  s00_wstrb = 0;
  logic         s00_wlast = 0, s00_wvalid = 0;
  wire          s00_wready;
  wire  [5:0]   s00_bid;
  wire  [1:0]   s00_bresp;
  wire          s00_bvalid;
  logic         s00_bready = 1;

  // ---------------- S01 / S02（纯读）----------------
  logic [5:0]  s01_arid = 0, s02_arid = 0;
  logic [63:0] s01_araddr = 0, s02_araddr = 0;
  logic [7:0]  s01_arlen = 0, s02_arlen = 0;
  logic [2:0]  s01_arsize = 3'd5, s02_arsize = 3'd5;
  logic [1:0]  s01_arburst = 2'b01, s02_arburst = 2'b01;
  logic        s01_arvalid = 0, s02_arvalid = 0;
  wire         s01_arready, s02_arready;
  wire  [5:0]  s01_rid, s02_rid;
  wire  [255:0] s01_rdata, s02_rdata;
  wire  [1:0]  s01_rresp, s02_rresp;
  wire         s01_rlast, s01_rvalid, s02_rlast, s02_rvalid;
  logic        s01_rready = 1, s02_rready = 1;

  // ---------------- M00 ----------------
  wire  [48:0]  m_awaddr;
  wire  [7:0]   m_awlen;
  wire  [2:0]   m_awsize;
  wire  [1:0]   m_awburst;
  wire          m_awvalid;
  wire  [127:0] m_wdata;
  wire  [15:0]  m_wstrb;
  wire          m_wlast, m_wvalid, m_bready;
  wire  [48:0]  m_araddr;
  wire  [7:0]   m_arlen;
  wire  [2:0]   m_arsize;
  wire  [1:0]   m_arburst;
  wire          m_arvalid, m_rready;
  wire          m_awready, m_wready, m_bvalid, m_arready, m_rvalid, m_rlast;
  wire  [1:0]   m_bresp, m_rresp;
  wire  [127:0] m_rdata;

  system_axi_smc_data_0 u_smc (
    .aclk(clk), .aresetn(reset_n),
    .S00_AXI_awid(s00_awid), .S00_AXI_awaddr(s00_awaddr), .S00_AXI_awlen(s00_awlen),
    .S00_AXI_awsize(s00_awsize), .S00_AXI_awburst(s00_awburst), .S00_AXI_awlock(1'b0),
    .S00_AXI_awcache(4'd0), .S00_AXI_awprot(3'd0), .S00_AXI_awqos(4'd0),
    .S00_AXI_awvalid(s00_awvalid), .S00_AXI_awready(s00_awready),
    .S00_AXI_wdata(s00_wdata), .S00_AXI_wstrb(s00_wstrb), .S00_AXI_wlast(s00_wlast),
    .S00_AXI_wvalid(s00_wvalid), .S00_AXI_wready(s00_wready),
    .S00_AXI_bid(s00_bid), .S00_AXI_bresp(s00_bresp), .S00_AXI_bvalid(s00_bvalid),
    .S00_AXI_bready(s00_bready),
    .S00_AXI_arid(s00_arid), .S00_AXI_araddr(s00_araddr), .S00_AXI_arlen(s00_arlen),
    .S00_AXI_arsize(s00_arsize), .S00_AXI_arburst(s00_arburst), .S00_AXI_arlock(1'b0),
    .S00_AXI_arcache(4'd0), .S00_AXI_arprot(3'd0), .S00_AXI_arqos(4'd0),
    .S00_AXI_arvalid(s00_arvalid), .S00_AXI_arready(s00_arready),
    .S00_AXI_rid(s00_rid), .S00_AXI_rdata(s00_rdata), .S00_AXI_rresp(s00_rresp),
    .S00_AXI_rlast(s00_rlast), .S00_AXI_rvalid(s00_rvalid), .S00_AXI_rready(s00_rready),
    .S01_AXI_arid(s01_arid), .S01_AXI_araddr(s01_araddr), .S01_AXI_arlen(s01_arlen),
    .S01_AXI_arsize(s01_arsize), .S01_AXI_arburst(s01_arburst), .S01_AXI_arlock(1'b0),
    .S01_AXI_arcache(4'd0), .S01_AXI_arprot(3'd0), .S01_AXI_arqos(4'd0),
    .S01_AXI_arvalid(s01_arvalid), .S01_AXI_arready(s01_arready),
    .S01_AXI_rid(s01_rid), .S01_AXI_rdata(s01_rdata), .S01_AXI_rresp(s01_rresp),
    .S01_AXI_rlast(s01_rlast), .S01_AXI_rvalid(s01_rvalid), .S01_AXI_rready(s01_rready),
    .S02_AXI_arid(s02_arid), .S02_AXI_araddr(s02_araddr), .S02_AXI_arlen(s02_arlen),
    .S02_AXI_arsize(s02_arsize), .S02_AXI_arburst(s02_arburst), .S02_AXI_arlock(1'b0),
    .S02_AXI_arcache(4'd0), .S02_AXI_arprot(3'd0), .S02_AXI_arqos(4'd0),
    .S02_AXI_arvalid(s02_arvalid), .S02_AXI_arready(s02_arready),
    .S02_AXI_rid(s02_rid), .S02_AXI_rdata(s02_rdata), .S02_AXI_rresp(s02_rresp),
    .S02_AXI_rlast(s02_rlast), .S02_AXI_rvalid(s02_rvalid), .S02_AXI_rready(s02_rready),
    .M00_AXI_awaddr(m_awaddr), .M00_AXI_awlen(m_awlen), .M00_AXI_awsize(m_awsize),
    .M00_AXI_awburst(m_awburst), .M00_AXI_awlock(), .M00_AXI_awcache(),
    .M00_AXI_awprot(), .M00_AXI_awqos(),
    .M00_AXI_awvalid(m_awvalid), .M00_AXI_awready(m_awready),
    .M00_AXI_wdata(m_wdata), .M00_AXI_wstrb(m_wstrb), .M00_AXI_wlast(m_wlast),
    .M00_AXI_wvalid(m_wvalid), .M00_AXI_wready(m_wready),
    .M00_AXI_bresp(m_bresp), .M00_AXI_bvalid(m_bvalid), .M00_AXI_bready(m_bready),
    .M00_AXI_araddr(m_araddr), .M00_AXI_arlen(m_arlen), .M00_AXI_arsize(m_arsize),
    .M00_AXI_arburst(m_arburst), .M00_AXI_arlock(), .M00_AXI_arcache(),
    .M00_AXI_arprot(), .M00_AXI_arqos(),
    .M00_AXI_arvalid(m_arvalid), .M00_AXI_arready(m_arready),
    .M00_AXI_rdata(m_rdata), .M00_AXI_rresp(m_rresp), .M00_AXI_rlast(m_rlast),
    .M00_AXI_rvalid(m_rvalid), .M00_AXI_rready(m_rready)
  );

  // ------------------------------------------------------------------
  // 官方从机：axi_bram_ctrl_test（VHDL，128b，14b 地址，深度 1024）
  //   BRAM 读数据接常量 0（只验证事务完成）
  // ------------------------------------------------------------------
  wire [13:0]  bram_addr;
  wire [15:0]  bram_we;
  wire [127:0] bram_wrdata;
  wire         bram_en, bram_rst, bram_clk;

  axi_bram_ctrl_test u_slv (
    .s_axi_aclk    (clk),
    .s_axi_aresetn (reset_n),
    .s_axi_awaddr  (m_awaddr[13:0]),
    .s_axi_awlen   (m_awlen),
    .s_axi_awsize  (m_awsize),
    .s_axi_awburst (m_awburst),
    .s_axi_awlock  (1'b0),
    .s_axi_awcache (4'd0),
    .s_axi_awprot  (3'd0),
    .s_axi_awvalid (m_awvalid),
    .s_axi_awready (m_awready),
    .s_axi_wdata   (m_wdata),
    .s_axi_wstrb   (m_wstrb),
    .s_axi_wlast   (m_wlast),
    .s_axi_wvalid  (m_wvalid),
    .s_axi_wready  (m_wready),
    .s_axi_bresp   (m_bresp),
    .s_axi_bvalid  (m_bvalid),
    .s_axi_bready  (m_bready),
    .s_axi_araddr  (m_araddr[13:0]),
    .s_axi_arlen   (m_arlen),
    .s_axi_arsize  (m_arsize),
    .s_axi_arburst (m_arburst),
    .s_axi_arlock  (1'b0),
    .s_axi_arcache (4'd0),
    .s_axi_arprot  (3'd0),
    .s_axi_arvalid (m_arvalid),
    .s_axi_arready (m_arready),
    .s_axi_rdata   (m_rdata),
    .s_axi_rresp   (m_rresp),
    .s_axi_rlast   (m_rlast),
    .s_axi_rvalid  (m_rvalid),
    .s_axi_rready  (m_rready),
    .bram_rst_a    (bram_rst),
    .bram_clk_a    (bram_clk),
    .bram_en_a     (bram_en),
    .bram_we_a     (bram_we),
    .bram_addr_a   (bram_addr),
    .bram_wrdata_a (bram_wrdata),
    .bram_rddata_a (128'd0)
  );

  // ------------------------------------------------------------------
  // 监视器：把「AR 发了几笔 / R 回来几拍 / RLAST 几次」分开计数，
  //         用于区分「请求发不出去」和「响应回不来」
  // ------------------------------------------------------------------
  int m_ar_hs = 0;      // M00 AR 握手次数
  int m_r_beat = 0;     // M00 R 拍数
  int m_r_last = 0;     // M00 RLAST 次数
  int s00_r_beat = 0, s01_r_beat = 0, s02_r_beat = 0;
  int s00_ar_hs = 0, s01_ar_hs = 0, s02_ar_hs = 0;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      m_ar_hs <= 0; m_r_beat <= 0; m_r_last <= 0;
      s00_r_beat <= 0; s01_r_beat <= 0; s02_r_beat <= 0;
      s00_ar_hs <= 0; s01_ar_hs <= 0; s02_ar_hs <= 0;
    end else begin
      // M00 侧
      if (m_arvalid && m_arready)   m_ar_hs   <= m_ar_hs + 1;
      if (m_rvalid  && m_rready) begin
        m_r_beat <= m_r_beat + 1;
        if (m_rlast) m_r_last <= m_r_last + 1;
      end
      // 各路 SI 侧
      if (s00_arvalid && s00_arready) s00_ar_hs <= s00_ar_hs + 1;
      if (s01_arvalid && s01_arready) s01_ar_hs <= s01_ar_hs + 1;
      if (s02_arvalid && s02_arready) s02_ar_hs <= s02_ar_hs + 1;
      if (s00_rvalid && s00_rready) s00_r_beat <= s00_r_beat + 1;
      if (s01_rvalid && s01_rready) s01_r_beat <= s01_r_beat + 1;
      if (s02_rvalid && s02_rready) s02_r_beat <= s02_r_beat + 1;
    end
  end

  // ------------------------------------------------------------------
  // 三路请求发生器（严格握手）
  // ------------------------------------------------------------------
  int d0=0, d1=0, d2=0, s0=0, s1=0, s2=0, cyc=0;

  // go：复位释放并稳定后置 1，才允许发起请求。
  //  ★关键：复位刚释放时 SmartConnect 内部仲裁器尚未就绪，
  //    此时立刻拉 arvalid 会被吞掉（实测每路第一笔丢失，M00 ar_hs = 3*(NREQ-1)）。
  logic go = 1'b0;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      s00_arvalid<=0; s01_arvalid<=0; s02_arvalid<=0;
      s00_araddr<=0; s01_araddr<=0; s02_araddr<=0;
      s0<=0; s1<=0; s2<=0; d0<=0; d1<=0; d2<=0; cyc<=0;
    end else begin
      cyc <= cyc + 1;

      if (go && s0 < NREQ) begin
        if (!s00_arvalid) begin
          s00_arvalid <= 1'b1;
          s00_araddr  <= 64'h0000_0000 + (64'(s0) << 5);
        end else if (s00_arready) begin
          s00_arvalid <= 1'b0; s0 <= s0 + 1;
        end
      end
      if (s00_rvalid && s00_rready && s00_rlast) d0 <= d0 + 1;

      if (go && s1 < NREQ) begin
        if (!s01_arvalid) begin
          s01_arvalid <= 1'b1;
          s01_araddr  <= 64'h0000_0100 + (64'(s1) << 5);
        end else if (s01_arready) begin
          s01_arvalid <= 1'b0; s1 <= s1 + 1;
        end
      end
      if (s01_rvalid && s01_rready && s01_rlast) d1 <= d1 + 1;

      if (go && s2 < NREQ) begin
        if (!s02_arvalid) begin
          s02_arvalid <= 1'b1;
          s02_araddr  <= 64'h0000_0200 + (64'(s2) << 5);
        end else if (s02_arready) begin
          s02_arvalid <= 1'b0; s2 <= s2 + 1;
        end
      end
      if (s02_rvalid && s02_rready && s02_rlast) d2 <= d2 + 1;
    end
  end

  // ------------------------------------------------------------------
  initial begin
    repeat (10) @(posedge clk);
    reset_n = 1;
    $display("[smc] reset released, NREQ=%0d", NREQ);
    repeat (100) @(posedge clk);      // 让 SmartConnect 内部仲裁器完全就绪
    go = 1'b1;
    $display("[smc] go (after 100-cycle settle)");
    repeat (30000) begin
      @(posedge clk);
      if (d0>=NREQ && d1>=NREQ && d2>=NREQ) break;
    end
    $display("[smc] ================ RESULT ================");
    $display("[smc] NREQ=%0d", NREQ);
    $display("[smc] S00(M_AXI)     : ar_hs=%0d r_beat=%0d rlast=%0d", s00_ar_hs, s00_r_beat, d0);
    $display("[smc] S01(M_AXI_EV)  : ar_hs=%0d r_beat=%0d rlast=%0d", s01_ar_hs, s01_r_beat, d1);
    $display("[smc] S02(M_AXI_APS) : ar_hs=%0d r_beat=%0d rlast=%0d", s02_ar_hs, s02_r_beat, d2);
    $display("[smc] M00(->slave)   : ar_hs=%0d r_beat=%0d rlast=%0d", m_ar_hs, m_r_beat, m_r_last);
    $display("[smc] cycles=%0d", cyc);
    if (d0>=NREQ && d1>=NREQ && d2>=NREQ)
      $display("[smc] PASS -- all 3 ports completed via axi_bram_ctrl");
    else
      $display("[smc] FAIL -- stuck (S00=%0d S01=%0d S02=%0d / need %0d)", d0, d1, d2, NREQ);
    $finish;
  end
endmodule
