// ============================================================================
//  tb_board_pl.sv —— 板级 PL 架构仿真（官方 IP 模型，非自制行为模型）
//
//  为什么是"板级"：
//    * DUT 例化的是 efhi_preprocess_ip_wrap —— 这正是 system.bd 里
//      system_efhi_0_0 的源文件，端口与板上完全一致。
//    * 三路主口（M_AXI / M_AXI_EV / M_AXI_APS）接到
//      system_axi_smc_data_0_sim_netlist.v（Vivado 生成的官方网表，
//      含 sarn/sawn/s00sic 等全部内部仲裁器）——不是手写 MUX。
//    * HP0 从机用官方 axi_bram_ctrl（VHDL 行为模型），代替 PS 的
//      S_AXI_HP0_FPD。
//    * native UI（app_*）按**板上现状**处理：system.bd 里根本没有 MIG
//      例化，app_rdy/app_wdf_rdy/app_rd_data_valid 在顶层无人驱动，
//      综合后被拉成常量 0。本 TB 显式给 0，等价于板上的真实情况。
//
//  PS 侧为什么用 TB 直驱寄存器：
//    system_zynq_ultra_ps_e_0 的官方仿真模型是 XTLM(SystemC)，
//    ModelSim SE 不支持 SystemC 协同仿真（export_simulation 只产出
//    .cxx/.mem，没有 vlog.prj）。因此 PS 的 M_AXI_HPM0_FPD 用 TB 的
//    AXI-Lite 主机代替，其余（数据通路/仲裁/悬空）全部是板上真实架构。
//
//  判据：
//    板上实测 tstate 恒停 T_CLEAR(6)，DBG0=0x2340。
//    若本 TB 复现同样现象 => 根因锁定为"native UI 悬空"，
//    与 MIG 校准与否无关。
// ============================================================================
`timescale 1ns/1ps
module tb_board_pl;

  localparam int IDW = 6;
  localparam int AW  = 64;
  localparam int DW  = 256;
  localparam int DWB = DW/8;      // 32

  // ---------------- 时钟 / 复位 ----------------
  logic clk = 1'b0;
  logic reset_n = 1'b0;
  always #5 clk = ~clk;            // 100 MHz

  // ---------------- AXI-Lite（代替 PS 的 HPM0）----------------
  logic [11:0] s_awaddr  = '0;
  logic        s_awvalid = 1'b0;
  wire         s_awready;
  logic [31:0] s_wdata   = '0;
  logic [3:0]  s_wstrb   = '0;
  logic        s_wvalid  = 1'b0;
  wire         s_wready;
  wire  [1:0]  s_bresp;
  wire         s_bvalid;
  logic        s_bready  = 1'b1;
  logic [11:0] s_araddr  = '0;
  logic        s_arvalid = 1'b0;
  wire         s_arready;
  wire  [31:0] s_rdata;
  wire  [1:0]  s_rresp;
  wire         s_rvalid;
  logic        s_rready  = 1'b1;

  // ---------------- 三路主口 → SmartConnect S00/S01/S02 ----------------
  // S00 = M_AXI
  wire  [IDW-1:0] m_awid;    wire [AW-1:0] m_awaddr;  wire [7:0] m_awlen;
  wire  [2:0]     m_awsize;  wire [1:0]    m_awburst; wire       m_awvalid;
  wire             m_awready;
  wire  [DW-1:0]  m_wdata;   wire [DWB-1:0] m_wstrb;  wire       m_wlast;
  wire             m_wvalid;  wire          m_wready;
  wire  [IDW-1:0] m_bid;     wire [1:0]    m_bresp;   wire       m_bvalid;
  wire             m_bready;
  wire  [IDW-1:0] m_arid;    wire [AW-1:0] m_araddr;  wire [7:0] m_arlen;
  wire  [2:0]     m_arsize;  wire [1:0]    m_arburst; wire       m_arvalid;
  wire             m_arready;
  wire  [IDW-1:0] m_rid;     wire [DW-1:0] m_rdata;   wire [1:0] m_rresp;
  wire             m_rlast;  wire          m_rvalid;  wire       m_rready;

  // S01 = M_AXI_EV
  wire  [IDW-1:0] ev_awid;   wire [AW-1:0] ev_awaddr; wire [7:0] ev_awlen;
  wire  [2:0]     ev_awsize; wire [1:0]    ev_awburst;wire        ev_awvalid;
  wire             ev_awready;
  wire  [DW-1:0]  ev_wdata;  wire [DWB-1:0] ev_wstrb; wire        ev_wlast;
  wire             ev_wvalid; wire          ev_wready;
  wire  [IDW-1:0] ev_bid;    wire [1:0]    ev_bresp;  wire        ev_bvalid;
  wire             ev_bready;
  wire  [IDW-1:0] ev_arid;   wire [AW-1:0] ev_araddr; wire [7:0]  ev_arlen;
  wire  [2:0]     ev_arsize; wire [1:0]    ev_arburst;wire         ev_arvalid;
  wire             ev_arready;
  wire  [IDW-1:0] ev_rid;    wire [DW-1:0] ev_rdata;  wire [1:0]  ev_rresp;
  wire             ev_rlast; wire          ev_rvalid; wire         ev_rready;

  // S02 = M_AXI_APS
  wire  [IDW-1:0] ap_awid;   wire [AW-1:0] ap_awaddr; wire [7:0] ap_awlen;
  wire  [2:0]     ap_awsize; wire [1:0]    ap_awburst;wire        ap_awvalid;
  wire             ap_awready;
  wire  [DW-1:0]  ap_wdata;  wire [DWB-1:0] ap_wstrb; wire        ap_wlast;
  wire             ap_wvalid; wire          ap_wready;
  wire  [IDW-1:0] ap_bid;    wire [1:0]    ap_bresp;  wire        ap_bvalid;
  wire             ap_bready;
  wire  [IDW-1:0] ap_arid;   wire [AW-1:0] ap_araddr; wire [7:0]  ap_arlen;
  wire  [2:0]     ap_arsize; wire [1:0]    ap_arburst;wire         ap_arvalid;
  wire             ap_arready;
  wire  [IDW-1:0] ap_rid;    wire [DW-1:0] ap_rdata;  wire [1:0]  ap_rresp;
  wire             ap_rlast; wire          ap_rvalid; wire         ap_rready;

  // ---------------- SmartConnect M00 → 官方 axi_bram_ctrl（128b）----------------
  wire  [AW-1:0]  m00_awaddr;  wire [7:0]  m00_awlen;  wire [2:0] m00_awsize;
  wire  [1:0]     m00_awburst; wire        m00_awvalid;wire        m00_awready;
  wire  [3:0]     m00_awcache; wire [2:0]  m00_awprot;
  wire  [127:0]   m00_wdata;   wire [15:0] m00_wstrb;  wire       m00_wlast;
  wire            m00_wvalid;  wire        m00_wready;
  wire  [1:0]     m00_bresp;   wire        m00_bvalid; wire       m00_bready;
  wire  [AW-1:0]  m00_araddr;  wire [7:0]  m00_arlen;  wire [2:0] m00_arsize;
  wire  [1:0]     m00_arburst; wire        m00_arvalid;wire        m00_arready;
  wire  [3:0]     m00_arcache; wire [2:0]  m00_arprot;
  wire  [127:0]   m00_rdata;   wire [1:0]  m00_rresp;  wire       m00_rlast;
  wire            m00_rvalid;  wire        m00_rready;

  // ---------------- BRAM 接口（axi_bram_ctrl 的 32b 单端口）----------------
  wire             bram_rst_a;
  wire             bram_clk_a;
  wire             bram_en_a;
  wire  [15:0]     bram_we_a;
  wire  [9:0]      bram_addr_a;
  wire  [31:0]     bram_wrdata_a;
  wire  [31:0]     bram_rddata_a;
  assign bram_rddata_a = 32'h0;     // 数据内容不参与判据，只验证事务能否完成

  // ==========================================================================
  //  DUT：就是 system.bd 里的 system_efhi_0_0
  // ==========================================================================
  efhi_preprocess_ip_wrap dut (
    .clk(clk),
    .reset_n(reset_n),
    // AXI-Lite
    .s_axi_awaddr(s_awaddr), .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
    .s_axi_wdata(s_wdata),   .s_axi_wstrb(s_wstrb),     .s_axi_wvalid(s_wvalid),
    .s_axi_wready(s_wready), .s_axi_bresp(s_bresp),     .s_axi_bvalid(s_bvalid),
    .s_axi_bready(s_bready),
    .s_axi_araddr(s_araddr), .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
    .s_axi_rdata(s_rdata),   .s_axi_rresp(s_rresp),     .s_axi_rvalid(s_rvalid),
    .s_axi_rready(s_rready),
    // M_AXI (S00)
    .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen),
    .m_axi_awsize(m_awsize), .m_axi_awburst(m_awburst), .m_axi_awvalid(m_awvalid),
    .m_axi_awready(m_awready),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
    .m_axi_wvalid(m_wvalid), .m_axi_wready(m_wready),
    .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(m_bvalid), .m_axi_bready(m_bready),
    .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen),
    .m_axi_arsize(m_arsize), .m_axi_arburst(m_arburst), .m_axi_arvalid(m_arvalid),
    .m_axi_arready(m_arready),
    .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp),
    .m_axi_rlast(m_rlast), .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready),
    // M_AXI_EV (S01)
    .m_axi_ev_awid(ev_awid), .m_axi_ev_awaddr(ev_awaddr), .m_axi_ev_awlen(ev_awlen),
    .m_axi_ev_awsize(ev_awsize), .m_axi_ev_awburst(ev_awburst),
    .m_axi_ev_awvalid(ev_awvalid), .m_axi_ev_awready(ev_awready),
    .m_axi_ev_wdata(ev_wdata), .m_axi_ev_wstrb(ev_wstrb), .m_axi_ev_wlast(ev_wlast),
    .m_axi_ev_wvalid(ev_wvalid), .m_axi_ev_wready(ev_wready),
    .m_axi_ev_bid(ev_bid), .m_axi_ev_bresp(ev_bresp),
    .m_axi_ev_bvalid(ev_bvalid), .m_axi_ev_bready(ev_bready),
    .m_axi_ev_arid(ev_arid), .m_axi_ev_araddr(ev_araddr), .m_axi_ev_arlen(ev_arlen),
    .m_axi_ev_arsize(ev_arsize), .m_axi_ev_arburst(ev_arburst),
    .m_axi_ev_arvalid(ev_arvalid), .m_axi_ev_arready(ev_arready),
    .m_axi_ev_rid(ev_rid), .m_axi_ev_rdata(ev_rdata), .m_axi_ev_rresp(ev_rresp),
    .m_axi_ev_rlast(ev_rlast), .m_axi_ev_rvalid(ev_rvalid), .m_axi_ev_rready(ev_rready),
    // M_AXI_APS (S02)
    .m_axi_aps_awid(ap_awid), .m_axi_aps_awaddr(ap_awaddr), .m_axi_aps_awlen(ap_awlen),
    .m_axi_aps_awsize(ap_awsize), .m_axi_aps_awburst(ap_awburst),
    .m_axi_aps_awvalid(ap_awvalid), .m_axi_aps_awready(ap_awready),
    .m_axi_aps_wdata(ap_wdata), .m_axi_aps_wstrb(ap_wstrb), .m_axi_aps_wlast(ap_wlast),
    .m_axi_aps_wvalid(ap_wvalid), .m_axi_aps_wready(ap_wready),
    .m_axi_aps_bid(ap_bid), .m_axi_aps_bresp(ap_bresp),
    .m_axi_aps_bvalid(ap_bvalid), .m_axi_aps_bready(ap_bready),
    .m_axi_aps_arid(ap_arid), .m_axi_aps_araddr(ap_araddr), .m_axi_aps_arlen(ap_arlen),
    .m_axi_aps_arsize(ap_arsize), .m_axi_aps_arburst(ap_arburst),
    .m_axi_aps_arvalid(ap_arvalid), .m_axi_aps_arready(ap_arready),
    .m_axi_aps_rid(ap_rid), .m_axi_aps_rdata(ap_rdata), .m_axi_aps_rresp(ap_rresp),
    .m_axi_aps_rlast(ap_rlast), .m_axi_aps_rvalid(ap_rvalid), .m_axi_aps_rready(ap_rready),
    // native UI —— ★板上真实情况：BD 里没有 MIG，这些输入悬空 ⇒ 综合成 0
    .ddr_ready        (1'b0),
    .app_rdy          (1'b0),
    .app_wdf_rdy      (1'b0),
    .app_rd_data      ({DW{1'b0}}),
    .app_rd_data_valid(1'b0),
    .app_rd_data_end  (1'b0)
    // app_addr/app_cmd/app_en/app_wdf_* 是 DUT 输出，不连（板上也是引出到悬空顶层端口）
  );

  // ==========================================================================
  //  官方 SmartConnect 网表（Vivado 生成，15 MB，含全部内部仲裁器）
  // ==========================================================================
  system_axi_smc_data_0 u_smc (
    .aclk(clk),
    .aresetn(reset_n),
    // ---- S00_AXI ← dut.m_axi ----
    .S00_AXI_awid(m_awid),       .S00_AXI_awaddr(m_awaddr), .S00_AXI_awlen(m_awlen),
    .S00_AXI_awsize(m_awsize),   .S00_AXI_awburst(m_awburst),
    .S00_AXI_awvalid(m_awvalid), .S00_AXI_awready(m_awready),
    .S00_AXI_wdata(m_wdata),     .S00_AXI_wstrb(m_wstrb),   .S00_AXI_wlast(m_wlast),
    .S00_AXI_wvalid(m_wvalid),   .S00_AXI_wready(m_wready),
    .S00_AXI_bid(m_bid),         .S00_AXI_bresp(m_bresp),
    .S00_AXI_bvalid(m_bvalid),   .S00_AXI_bready(m_bready),
    .S00_AXI_arid(m_arid),       .S00_AXI_araddr(m_araddr), .S00_AXI_arlen(m_arlen),
    .S00_AXI_arsize(m_arsize),   .S00_AXI_arburst(m_arburst),
    .S00_AXI_arvalid(m_arvalid), .S00_AXI_arready(m_arready),
    .S00_AXI_rid(m_rid),         .S00_AXI_rdata(m_rdata),   .S00_AXI_rresp(m_rresp),
    .S00_AXI_rlast(m_rlast),     .S00_AXI_rvalid(m_rvalid), .S00_AXI_rready(m_rready),
    // ---- S01_AXI ← dut.m_axi_ev ----
    .S01_AXI_awid(ev_awid),       .S01_AXI_awaddr(ev_awaddr), .S01_AXI_awlen(ev_awlen),
    .S01_AXI_awsize(ev_awsize),   .S01_AXI_awburst(ev_awburst),
    .S01_AXI_awvalid(ev_awvalid), .S01_AXI_awready(ev_awready),
    .S01_AXI_wdata(ev_wdata),     .S01_AXI_wstrb(ev_wstrb),   .S01_AXI_wlast(ev_wlast),
    .S01_AXI_wvalid(ev_wvalid),   .S01_AXI_wready(ev_wready),
    .S01_AXI_bid(ev_bid),         .S01_AXI_bresp(ev_bresp),
    .S01_AXI_bvalid(ev_bvalid),   .S01_AXI_bready(ev_bready),
    .S01_AXI_arid(ev_arid),       .S01_AXI_araddr(ev_araddr), .S01_AXI_arlen(ev_arlen),
    .S01_AXI_arsize(ev_arsize),   .S01_AXI_arburst(ev_arburst),
    .S01_AXI_arvalid(ev_arvalid), .S01_AXI_arready(ev_arready),
    .S01_AXI_rid(ev_rid),         .S01_AXI_rdata(ev_rdata),   .S01_AXI_rresp(ev_rresp),
    .S01_AXI_rlast(ev_rlast),     .S01_AXI_rvalid(ev_rvalid), .S01_AXI_rready(ev_rready),
    // ---- S02_AXI ← dut.m_axi_aps ----
    .S02_AXI_awid(ap_awid),       .S02_AXI_awaddr(ap_awaddr), .S02_AXI_awlen(ap_awlen),
    .S02_AXI_awsize(ap_awsize),   .S02_AXI_awburst(ap_awburst),
    .S02_AXI_awvalid(ap_awvalid), .S02_AXI_awready(ap_awready),
    .S02_AXI_wdata(ap_wdata),     .S02_AXI_wstrb(ap_wstrb),   .S02_AXI_wlast(ap_wlast),
    .S02_AXI_wvalid(ap_wvalid),   .S02_AXI_wready(ap_wready),
    .S02_AXI_bid(ap_bid),         .S02_AXI_bresp(ap_bresp),
    .S02_AXI_bvalid(ap_bvalid),   .S02_AXI_bready(ap_bready),
    .S02_AXI_arid(ap_arid),       .S02_AXI_araddr(ap_araddr), .S02_AXI_arlen(ap_arlen),
    .S02_AXI_arsize(ap_arsize),   .S02_AXI_arburst(ap_arburst),
    .S02_AXI_arvalid(ap_arvalid), .S02_AXI_arready(ap_arready),
    .S02_AXI_rid(ap_rid),         .S02_AXI_rdata(ap_rdata),   .S02_AXI_rresp(ap_rresp),
    .S02_AXI_rlast(ap_rlast),     .S02_AXI_rvalid(ap_rvalid), .S02_AXI_rready(ap_rready),
    // ---- M00_AXI → 官方 axi_bram_ctrl（128b，代替 PS HP0）----
    .M00_AXI_awaddr(m00_awaddr), .M00_AXI_awlen(m00_awlen), .M00_AXI_awsize(m00_awsize),
    .M00_AXI_awburst(m00_awburst), .M00_AXI_awcache(m00_awcache), .M00_AXI_awprot(m00_awprot),
    .M00_AXI_awvalid(m00_awvalid), .M00_AXI_awready(m00_awready),
    .M00_AXI_wdata(m00_wdata), .M00_AXI_wstrb(m00_wstrb), .M00_AXI_wlast(m00_wlast),
    .M00_AXI_wvalid(m00_wvalid), .M00_AXI_wready(m00_wready),
    .M00_AXI_bresp(m00_bresp), .M00_AXI_bvalid(m00_bvalid), .M00_AXI_bready(m00_bready),
    .M00_AXI_araddr(m00_araddr), .M00_AXI_arlen(m00_arlen), .M00_AXI_arsize(m00_arsize),
    .M00_AXI_arburst(m00_arburst), .M00_AXI_arcache(m00_arcache), .M00_AXI_arprot(m00_arprot),
    .M00_AXI_arvalid(m00_arvalid), .M00_AXI_arready(m00_arready),
    .M00_AXI_rdata(m00_rdata), .M00_AXI_rresp(m00_rresp),
    .M00_AXI_rlast(m00_rlast), .M00_AXI_rvalid(m00_rvalid), .M00_AXI_rready(m00_rready)
  );

  // ==========================================================================
  //  官方 axi_bram_ctrl（VHDL 行为模型，代替 PS 的 S_AXI_HP0_FPD）
  // ==========================================================================
  axi_bram_ctrl_test u_hp0 (
    .s_axi_aclk(clk),
    .s_axi_aresetn(reset_n),
    .s_axi_awaddr(m00_awaddr[31:0]), .s_axi_awlen(m00_awlen), .s_axi_awsize(m00_awsize),
    .s_axi_awburst(m00_awburst), .s_axi_awcache(m00_awcache), .s_axi_awprot(m00_awprot),
    .s_axi_awvalid(m00_awvalid), .s_axi_awready(m00_awready),
    .s_axi_wdata(m00_wdata), .s_axi_wstrb(m00_wstrb), .s_axi_wlast(m00_wlast),
    .s_axi_wvalid(m00_wvalid), .s_axi_wready(m00_wready),
    .s_axi_bresp(m00_bresp), .s_axi_bvalid(m00_bvalid), .s_axi_bready(m00_bready),
    .s_axi_araddr(m00_araddr[31:0]), .s_axi_arlen(m00_arlen), .s_axi_arsize(m00_arsize),
    .s_axi_arburst(m00_arburst), .s_axi_arcache(m00_arcache), .s_axi_arprot(m00_arprot),
    .s_axi_arvalid(m00_arvalid), .s_axi_arready(m00_arready),
    .s_axi_rdata(m00_rdata), .s_axi_rresp(m00_rresp),
    .s_axi_rlast(m00_rlast), .s_axi_rvalid(m00_rvalid), .s_axi_rready(m00_rready),
    .bram_rst_a(bram_rst_a), .bram_clk_a(bram_clk_a), .bram_en_a(bram_en_a),
    .bram_we_a(bram_we_a), .bram_addr_a(bram_addr_a),
    .bram_wrdata_a(bram_wrdata_a), .bram_rddata_a(bram_rddata_a)
  );

  // ==========================================================================
  //  AXI-Lite 主机（代替 PS 的 M_AXI_HPM0_FPD）
  // ==========================================================================
  task automatic axi_write(input [11:0] a, input [31:0] d);
    @(posedge clk);
    s_awaddr <= a; s_awvalid <= 1'b1;
    s_wdata  <= d; s_wstrb <= 4'hF; s_wvalid <= 1'b1;
    fork
      begin : aw_hs
        @(posedge clk);
        while (!s_awready) @(posedge clk);
        s_awvalid <= 1'b0;
      end
      begin : w_hs
        @(posedge clk);
        while (!s_wready) @(posedge clk);
        s_wvalid <= 1'b0;
      end
    join
    @(posedge clk);
    while (!s_bvalid) @(posedge clk);
    @(posedge clk);
  endtask

  task automatic axi_read(input [11:0] a, output [31:0] d);
    @(posedge clk);
    s_araddr <= a; s_arvalid <= 1'b1;
    @(posedge clk);
    while (!s_arready) @(posedge clk);
    s_arvalid <= 1'b0;
    while (!s_rvalid) @(posedge clk);
    d = s_rdata;
    @(posedge clk);
  endtask

  // ---------------- 主流程 ----------------
  logic [31:0] status, dbg0, dbg2;
  int          poll;

  initial begin
    reset_n = 1'b0;
    repeat (30) @(posedge clk);
    reset_n = 1'b1;
    repeat (100) @(posedge clk);
    $display("[brd] reset released. native-UI forced to 0 (board-accurate)");

    // 清 STATUS
    axi_write(12'h008, 32'h0);      // CTRL = 0
    axi_read (12'h038, status);
    $display("[brd] before start: STATUS=0x%08h", status);

    // START
    axi_write(12'h008, 32'h1);
    $display("[brd] START issued");

    for (poll = 0; poll < 200; poll++) begin
      axi_read(12'h038, status);
      axi_read(12'h0B0, dbg0);
      axi_read(12'h0B4, dbg2);
      $display("[brd] poll %0d STATUS=0x%08h DBG0=0x%08h tstate=%0d DBG2=0x%08h",
               poll, status, dbg0, (dbg0 >> 7) & 3'h7, dbg2);
      if (status[0] == 1'b0 && poll > 2) begin
        $display("[brd] BUSY cleared => finished");
        break;
      end
    end

    $display("[brd] ================ RESULT ================");
    $display("[brd] final STATUS=0x%08h DBG0=0x%08h tstate=%0d", status, dbg0, (dbg0>>7)&3'h7);
    if (((dbg0 >> 7) & 3'h7) == 3'd6)
      $display("[brd] REPRODUCED: stuck in T_CLEAR(6) with native-UI tied to 0");
    else
      $display("[brd] tstate advanced to %0d (NOT stuck in T_CLEAR)", (dbg0>>7)&3'h7);
    $display("[brd] ==========================================");
    $finish;
  end

  initial begin
    #2000000;                       // 2 ms 超时
    $display("[brd] TIMEOUT");
    $finish;
  end

endmodule
