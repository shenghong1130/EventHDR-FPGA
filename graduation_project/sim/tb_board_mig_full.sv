// ============================================================================
//  tb_board_mig.sv —— 板级架构仿真（与 efhi_axu15eg_top.v 一致的连接）
//
//  与上一版 TB 的关键区别：
//    ★ native UI 不再是 "悬空" —— 它接的是**官方 ddr4_0 MIG 网表**
//      （fpga/.../srcs/sources_1/ip/ddr4_0/ddr4_0_sim_netlist.v, 11.3MB）
//      这正是 efhi_axu15eg_top.v 里 u_mig 的真实模型。
//
//  连接关系（逐条对应 efhi_axu15eg_top.v）：
//      clk_200m ──────────────► u_mig.c0_sys_clk_i
//      u_mig.c0_init_calib_complete ──► dut.ddr_ready
//      u_mig.c0_ddr4_ui_clk ──────────► dut.clk_ui
//      dut.app_*  ↔  u_mig.c0_ddr4_app_*        （native UI 全连通）
//      dut.m_axi / m_axi_ev / m_axi_aps ──► 官方 SmartConnect 网表 ──►
//                                           官方 axi_bram_ctrl（代替 PS HP0）
//      AXI-Lite ← TB 主机（代替 PS 的 M_AXI_HPM0_FPD）
//
//  为什么 PS 用 TB 代替：
//    system_zynq_ultra_ps_e_0 的官方仿真模型是 XTLM(SystemC)，
//    ModelSim SE 不支持 SystemC 协同仿真（export_simulation 只产出
//    .cxx/.mem，没有 vlog.prj）。除 PS 外，本 TB 的每个 IP 都是官方模型。
//
//  判据（回答"为什么 T_CLEAR 卡住"）：
//    1) c0_ddr4_ui_clk 是否翻转  —— 不翻转则 ui_async_bridge 的 CDC 停摆
//    2) c0_init_calib_complete 是否拉高 —— 不拉高则 app_rdy 恒 0
//    3) START 后 tstate 能否离开 T_CLEAR(6)
// ============================================================================
`timescale 1ns/1ps
module tb_board_mig_full;

  localparam int IDW = 6;
  localparam int AW  = 64;
  localparam int DW  = 256;
  localparam int DWB = DW/8;

  // ---------------- 时钟 ----------------
  logic clk    = 1'b0;          // 100 MHz  (pl_clk0)
  logic clk200 = 1'b0;          // 200 MHz  (IBUFDS+BUFG 输出)
  always #5   clk    = ~clk;    // 100 MHz
  always #2.5 clk200 = ~clk200; // 200 MHz

  logic reset_n = 1'b0;         // AXI 域复位（低有效）
  logic mig_rst = 1'b1;         // MIG 复位（高有效）

  // ---------------- MIG 输出 ----------------
  wire        ui_clk;
  wire        init_calib_mig;      // MIG 网表原始输出（c0_init_calib_complete）
  // ★原版这里是 `assign init_calib = 1'b1;`（强制通过），导致：
  //   · MIG 校准从没被验证过
  //   · app_rdy 恒 0 时 T_CLEAR 静默挂死，却看不出来
  //   现在接真实输出。整板仿真实测校准 @4188 ns（很快），不改超时也没问题。
  wire        init_calib;
  assign      init_calib = init_calib_mig;
  wire [255:0] mig_rd_data;
  wire        mig_rd_valid;
  wire        mig_rd_end;
  wire        mig_app_rdy;
  wire        mig_wdf_rdy;

  // native UI 连线（dut -> mig 方向）
  wire [28:0]  app_addr;
  wire [2:0]   app_cmd;
  wire         app_en;
  wire [255:0] app_wdf_data;
  wire         app_wdf_wren, app_wdf_end;
  wire [31:0]  app_wdf_mask;

  // ---------------- AXI-Lite（代替 PS HPM0）----------------
  logic [11:0] s_awaddr  = '0;  logic s_awvalid = 1'b0;  wire s_awready;
  logic [31:0] s_wdata   = '0;  logic [3:0] s_wstrb = '0; logic s_wvalid = 1'b0;
  wire         s_wready;
  wire  [1:0]  s_bresp;         wire  s_bvalid;          logic s_bready = 1'b1;
  logic [11:0] s_araddr  = '0;  logic s_arvalid = 1'b0;  wire  s_arready;
  wire  [31:0] s_rdata;         wire  [1:0] s_rresp;     wire  s_rvalid;
  logic        s_rready  = 1'b1;

  // ---------------- 三路主口 ----------------
  wire [IDW-1:0] m_awid;    wire [AW-1:0] m_awaddr;  wire [7:0] m_awlen;
  wire [2:0]     m_awsize;  wire [1:0]    m_awburst; wire m_awvalid; wire m_awready;
  wire [DW-1:0]  m_wdata;   wire [DWB-1:0] m_wstrb;  wire m_wlast;   wire m_wvalid; wire m_wready;
  wire [IDW-1:0] m_bid;     wire [1:0]    m_bresp;   wire m_bvalid;  wire m_bready;
  wire [IDW-1:0] m_arid;    wire [AW-1:0] m_araddr;  wire [7:0] m_arlen;
  wire [2:0]     m_arsize;  wire [1:0]    m_arburst; wire m_arvalid; wire m_arready;
  wire [IDW-1:0] m_rid;     wire [DW-1:0] m_rdata;   wire [1:0] m_rresp;
  wire           m_rlast;   wire          m_rvalid;  wire m_rready;

  wire [IDW-1:0] ev_awid;   wire [AW-1:0] ev_awaddr; wire [7:0] ev_awlen;
  wire [2:0]     ev_awsize; wire [1:0]    ev_awburst;wire ev_awvalid; wire ev_awready;
  wire [DW-1:0]  ev_wdata;  wire [DWB-1:0] ev_wstrb; wire ev_wlast;   wire ev_wvalid; wire ev_wready;
  wire [IDW-1:0] ev_bid;    wire [1:0]    ev_bresp;  wire ev_bvalid;  wire ev_bready;
  wire [IDW-1:0] ev_arid;   wire [AW-1:0] ev_araddr; wire [7:0] ev_arlen;
  wire [2:0]     ev_arsize; wire [1:0]    ev_arburst;wire ev_arvalid; wire ev_arready;
  wire [IDW-1:0] ev_rid;    wire [DW-1:0] ev_rdata;  wire [1:0] ev_rresp;
  wire           ev_rlast;  wire          ev_rvalid; wire ev_rready;

  wire [IDW-1:0] ap_awid;   wire [AW-1:0] ap_awaddr; wire [7:0] ap_awlen;
  wire [2:0]     ap_awsize; wire [1:0]    ap_awburst;wire ap_awvalid; wire ap_awready;
  wire [DW-1:0]  ap_wdata;  wire [DWB-1:0] ap_wstrb; wire ap_wlast;   wire ap_wvalid; wire ap_wready;
  wire [IDW-1:0] ap_bid;    wire [1:0]    ap_bresp;  wire ap_bvalid;  wire ap_bready;
  wire [IDW-1:0] ap_arid;   wire [AW-1:0] ap_araddr; wire [7:0] ap_arlen;
  wire [2:0]     ap_arsize; wire [1:0]    ap_arburst;wire ap_arvalid; wire ap_arready;
  wire [IDW-1:0] ap_rid;    wire [DW-1:0] ap_rdata;  wire [1:0] ap_rresp;
  wire           ap_rlast;  wire          ap_rvalid; wire ap_rready;

  // ---------------- SmartConnect M00 -> axi_bram_ctrl ----------------
  wire [48:0] m00_awaddr; wire [7:0] m00_awlen; wire [2:0] m00_awsize;
  wire [1:0]     m00_awburst;wire [3:0] m00_awcache; wire [2:0] m00_awprot;
  wire           m00_awvalid;wire m00_awready;
  wire [127:0]   m00_wdata;  wire [15:0] m00_wstrb; wire m00_wlast;
  wire           m00_wvalid; wire m00_wready;
  wire [1:0]     m00_bresp;  wire m00_bvalid;       wire m00_bready;
  wire [48:0] m00_araddr; wire [7:0] m00_arlen;  wire [2:0] m00_arsize;
  wire [1:0]     m00_arburst;wire [3:0] m00_arcache;wire [2:0] m00_arprot;
  wire           m00_arvalid;wire m00_arready;
  wire [127:0]   m00_rdata;  wire [1:0] m00_rresp;  wire m00_rlast;
  wire           m00_rvalid; wire m00_rready;

  // ★原版接 axi_bram_ctrl_test，但它有两个致命问题：
  //   1) .s_axi_awaddr(m00_awaddr[13:0]) 只截 14 位
  //      ⇒ EV 0x0100_0000 / APS 0x0200_0000 / OUT 0x0700_0000 / LDR 0x0740_0000
  //        四个窗口全重叠到同一个 16 KB 空间
  //   2) assign bram_rddata_a = 128'h0  ⇒ 读回恒 0 ⇒ DUT 读不到任何真实数据
  //   ⇒ 只能验状态机，做不了 golden 逐字节比对。
  //   改成 axi_slv_ram（明文 RTL，已编译）+ TB 内 mem 阵列 + 地址译码。
  localparam int MEM_MB    = 20;
  localparam int MEM_BYTES = MEM_MB * 1024 * 1024;
  localparam int OFF_APS   = 8  * 1024 * 1024;
  localparam int OFF_OUT   = 12 * 1024 * 1024;
  localparam int OFF_LDR   = 16 * 1024 * 1024;

  logic [7:0] mem [0:MEM_BYTES-1];
  // ★必须清零：未装载过的区读到 X 会一路污染累加/量化（历史：TB 由 5/5 变 0/5）
  initial for (int mi = 0; mi < MEM_BYTES; mi++) mem[mi] = 8'h00;

  // AXI 字节地址 → mem 线性索引；-1 = 不在已建模窗口
  function automatic int amap(input logic [47:0] a);
    case (a[31:24])
      8'h01:   return 0       + int'(a[23:0]);    // EV  8 MB
      8'h02:   return OFF_APS + int'(a[21:0]);    // APS 4 MB
      8'h07: begin
        if (a[22]) return OFF_LDR + int'(a[21:0]); // LDR 0x0740_0000 起 4 MB
        else       return OFF_OUT + int'(a[21:0]); // OUT 0x0700_0000 起 4 MB
      end
      default: return -1;
    endcase
  endfunction

  // axi_slv_ram 暴露的存储口
  wire         hp0_mem_wr_en;
  wire [47:0]  hp0_mem_wr_addr;
  wire [127:0] hp0_mem_wr_data;
  wire [15:0]  hp0_mem_wr_strb;
  wire [47:0]  hp0_mem_rd_addr;
  // ★mem_rd_data 由 TB 的 always_comb 驱动 ⇒ 必须是 logic（wire 会被 vlog-2110 拒）
  logic [127:0] hp0_mem_rd_data;
  wire [2:0]   hp0_bid, hp0_rid;
  wire [1:0]   hp0_bresp, hp0_rresp;

  // ==========================================================================
  //  DUT = BD 里的 system_efhi_0_0（= ip_wrap）
  // ==========================================================================
  efhi_preprocess_ip_wrap dut (
    .clk(clk), .reset_n(reset_n),
    .clk_ui(ui_clk),                 // ★ MIG 的 ui_clk
    .ddr_ready(init_calib),          // ★ init_calib_complete
    // AXI-Lite
    .s_axi_awaddr(s_awaddr), .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
    .s_axi_wdata(s_wdata), .s_axi_wstrb(s_wstrb), .s_axi_wvalid(s_wvalid), .s_axi_wready(s_wready),
    .s_axi_bresp(s_bresp), .s_axi_bvalid(s_bvalid), .s_axi_bready(s_bready),
    .s_axi_araddr(s_araddr), .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
    .s_axi_rdata(s_rdata), .s_axi_rresp(s_rresp), .s_axi_rvalid(s_rvalid), .s_axi_rready(s_rready),
    // M_AXI
    .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen),
    .m_axi_awsize(m_awsize), .m_axi_awburst(m_awburst), .m_axi_awvalid(m_awvalid), .m_axi_awready(m_awready),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
    .m_axi_wvalid(m_wvalid), .m_axi_wready(m_wready),
    .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(m_bvalid), .m_axi_bready(m_bready),
    .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen),
    .m_axi_arsize(m_arsize), .m_axi_arburst(m_arburst), .m_axi_arvalid(m_arvalid), .m_axi_arready(m_arready),
    .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp),
    .m_axi_rlast(m_rlast), .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready),
    // M_AXI_EV —— ★ BD 里 S01 是 READ_ONLY，写侧无端口 ⇒ 写通道接常量
    .m_axi_ev_awid(ev_awid), .m_axi_ev_awaddr(ev_awaddr), .m_axi_ev_awlen(ev_awlen),
    .m_axi_ev_awsize(ev_awsize), .m_axi_ev_awburst(ev_awburst),
    .m_axi_ev_awvalid(ev_awvalid), .m_axi_ev_awready(1'b0),
    .m_axi_ev_wdata(ev_wdata), .m_axi_ev_wstrb(ev_wstrb), .m_axi_ev_wlast(ev_wlast),
    .m_axi_ev_wvalid(ev_wvalid), .m_axi_ev_wready(1'b0),
    .m_axi_ev_bid({IDW{1'b0}}), .m_axi_ev_bresp(2'b00),
    .m_axi_ev_bvalid(1'b0), .m_axi_ev_bready(ev_bready),
    .m_axi_ev_arid(ev_arid), .m_axi_ev_araddr(ev_araddr), .m_axi_ev_arlen(ev_arlen),
    .m_axi_ev_arsize(ev_arsize), .m_axi_ev_arburst(ev_arburst),
    .m_axi_ev_arvalid(ev_arvalid), .m_axi_ev_arready(ev_arready),
    .m_axi_ev_rid(ev_rid), .m_axi_ev_rdata(ev_rdata), .m_axi_ev_rresp(ev_rresp),
    .m_axi_ev_rlast(ev_rlast), .m_axi_ev_rvalid(ev_rvalid), .m_axi_ev_rready(ev_rready),
    // M_AXI_APS —— ★ BD 里 S02 也是 READ_ONLY
    .m_axi_aps_awid(ap_awid), .m_axi_aps_awaddr(ap_awaddr), .m_axi_aps_awlen(ap_awlen),
    .m_axi_aps_awsize(ap_awsize), .m_axi_aps_awburst(ap_awburst),
    .m_axi_aps_awvalid(ap_awvalid), .m_axi_aps_awready(1'b0),
    .m_axi_aps_wdata(ap_wdata), .m_axi_aps_wstrb(ap_wstrb), .m_axi_aps_wlast(ap_wlast),
    .m_axi_aps_wvalid(ap_wvalid), .m_axi_aps_wready(1'b0),
    .m_axi_aps_bid({IDW{1'b0}}), .m_axi_aps_bresp(2'b00),
    .m_axi_aps_bvalid(1'b0), .m_axi_aps_bready(ap_bready),
    .m_axi_aps_arid(ap_arid), .m_axi_aps_araddr(ap_araddr), .m_axi_aps_arlen(ap_arlen),
    .m_axi_aps_arsize(ap_arsize), .m_axi_aps_arburst(ap_arburst),
    .m_axi_aps_arvalid(ap_arvalid), .m_axi_aps_arready(ap_arready),
    .m_axi_aps_rid(ap_rid), .m_axi_aps_rdata(ap_rdata), .m_axi_aps_rresp(ap_rresp),
    .m_axi_aps_rlast(ap_rlast), .m_axi_aps_rvalid(ap_rvalid), .m_axi_aps_rready(ap_rready),
    // native UI —— ★接到官方 MIG
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(mig_app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(mig_wdf_rdy),
    .app_rd_data(mig_rd_data), .app_rd_data_valid(mig_rd_valid), .app_rd_data_end(mig_rd_end)
  );

  // ==========================================================================
  //  官方 SmartConnect 网表
  // ==========================================================================
  system_axi_smc_data_0 u_smc (
    .aclk(clk), .aresetn(reset_n),
    .S00_AXI_awid(m_awid), .S00_AXI_awaddr(m_awaddr), .S00_AXI_awlen(m_awlen),
    .S00_AXI_awsize(m_awsize), .S00_AXI_awburst(m_awburst),
    .S00_AXI_awvalid(m_awvalid), .S00_AXI_awready(m_awready),
    .S00_AXI_wdata(m_wdata), .S00_AXI_wstrb(m_wstrb), .S00_AXI_wlast(m_wlast),
    .S00_AXI_wvalid(m_wvalid), .S00_AXI_wready(m_wready),
    .S00_AXI_bid(m_bid), .S00_AXI_bresp(m_bresp), .S00_AXI_bvalid(m_bvalid), .S00_AXI_bready(m_bready),
    .S00_AXI_arid(m_arid), .S00_AXI_araddr(m_araddr), .S00_AXI_arlen(m_arlen),
    .S00_AXI_arsize(m_arsize), .S00_AXI_arburst(m_arburst),
    .S00_AXI_arvalid(m_arvalid), .S00_AXI_arready(m_arready),
    .S00_AXI_rid(m_rid), .S00_AXI_rdata(m_rdata), .S00_AXI_rresp(m_rresp),
    .S00_AXI_rlast(m_rlast), .S00_AXI_rvalid(m_rvalid), .S00_AXI_rready(m_rready),
    // S01/S02 是 READ_ONLY：只有 ar/r 通道
    .S01_AXI_arid(ev_arid), .S01_AXI_araddr(ev_araddr), .S01_AXI_arlen(ev_arlen),
    .S01_AXI_arsize(ev_arsize), .S01_AXI_arburst(ev_arburst),
    .S01_AXI_arlock(1'b0), .S01_AXI_arcache(4'h0), .S01_AXI_arprot(3'h0), .S01_AXI_arqos(4'h0),
    .S01_AXI_arvalid(ev_arvalid), .S01_AXI_arready(ev_arready),
    .S01_AXI_rid(ev_rid), .S01_AXI_rdata(ev_rdata), .S01_AXI_rresp(ev_rresp),
    .S01_AXI_rlast(ev_rlast), .S01_AXI_rvalid(ev_rvalid), .S01_AXI_rready(ev_rready),
    .S02_AXI_arid(ap_arid), .S02_AXI_araddr(ap_araddr), .S02_AXI_arlen(ap_arlen),
    .S02_AXI_arsize(ap_arsize), .S02_AXI_arburst(ap_arburst),
    .S02_AXI_arlock(1'b0), .S02_AXI_arcache(4'h0), .S02_AXI_arprot(3'h0), .S02_AXI_arqos(4'h0),
    .S02_AXI_arvalid(ap_arvalid), .S02_AXI_arready(ap_arready),
    .S02_AXI_rid(ap_rid), .S02_AXI_rdata(ap_rdata), .S02_AXI_rresp(ap_rresp),
    .S02_AXI_rlast(ap_rlast), .S02_AXI_rvalid(ap_rvalid), .S02_AXI_rready(ap_rready),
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
  //  官方 axi_bram_ctrl（代替 PS S_AXI_HP0_FPD）
  // ==========================================================================
  axi_slv_ram #(.DATA_W(128), .ADDR_W(48), .ID_W(3), .STB_W(16), .MAXQ(16)) u_hp0 (
    .clk(clk), .reset_n(reset_n),
    .s_awid(3'd0), .s_awaddr(m00_awaddr[47:0]), .s_awlen(m00_awlen), .s_awsize(m00_awsize),
    .s_awburst(m00_awburst), .s_awvalid(m00_awvalid), .s_awready(m00_awready),
    .s_wdata(m00_wdata), .s_wstrb(m00_wstrb), .s_wlast(m00_wlast),
    .s_wvalid(m00_wvalid), .s_wready(m00_wready),
    .s_bid(hp0_bid), .s_bresp(hp0_bresp), .s_bvalid(m00_bvalid), .s_bready(m00_bready),
    .s_arid(3'd0), .s_araddr(m00_araddr[47:0]), .s_arlen(m00_arlen), .s_arsize(m00_arsize),
    .s_arburst(m00_arburst), .s_arvalid(m00_arvalid), .s_arready(m00_arready),
    .s_rid(hp0_rid), .s_rdata(m00_rdata), .s_rresp(hp0_rresp),
    .s_rlast(m00_rlast), .s_rvalid(m00_rvalid), .s_rready(m00_rready),
    .mem_wr_en(hp0_mem_wr_en), .mem_wr_addr(hp0_mem_wr_addr),
    .mem_wr_data(hp0_mem_wr_data), .mem_wr_strb(hp0_mem_wr_strb),
    .mem_rd_addr(hp0_mem_rd_addr), .mem_rd_data(hp0_mem_rd_data)
  );

  assign m00_bresp = hp0_bresp;
  assign m00_rresp = hp0_rresp;

  // mem 写：128b = 16 字节，按 wstrb 逐字节落 mem；跨窗口的字节丢弃并计数
  int unsigned mem_drop_beats = 0;
  always @(posedge clk) begin
    if (hp0_mem_wr_en) begin
      automatic int drop_this = 0;
      for (int i = 0; i < 16; i++) begin
        if (hp0_mem_wr_strb[i]) begin
          automatic int ix = amap(hp0_mem_wr_addr + 48'(i));
          if (ix >= 0 && ix < MEM_BYTES)
            mem[ix] <= hp0_mem_wr_data[i*8 +: 8];
          else
            drop_this++;
        end
      end
      if (drop_this > 0) begin
        if (mem_drop_beats < 8)
          $display("[mem] !!! 本笔写有 %0d/16 字节落在建模窗口外：addr=%h @%0t",
                   drop_this, hp0_mem_wr_addr, $time);
        mem_drop_beats <= mem_drop_beats + 1;
      end
    end
  end

  // mem 读：SMC 只有一个 MI ⇒ 只拼一份 128b（低字节 = mem[addr+0]）
  always_comb begin
    for (int i = 0; i < 16; i++) begin
      automatic int ix_h = amap(hp0_mem_rd_addr + 48'(i));
      hp0_mem_rd_data[i*8 +: 8] = (ix_h >= 0 && ix_h < MEM_BYTES) ? mem[ix_h] : 8'h00;
    end
  end

  // ==========================================================================
  //  ★官方 MIG 网表（ddr4_v2_2_17）—— 这就是板上的 u_mig
  // ==========================================================================
  ddr4_0 u_mig (
    .sys_rst                 (mig_rst),
    .c0_sys_clk_i            (clk200),
    .c0_ddr4_ui_clk          (ui_clk),
    .c0_ddr4_ui_clk_sync_rst (),
    .c0_init_calib_complete  (init_calib_mig),
    .c0_ddr4_app_addr        (app_addr),
    .c0_ddr4_app_cmd         (app_cmd),
    .c0_ddr4_app_en          (app_en),
    .c0_ddr4_app_hi_pri      (1'b0),
    .c0_ddr4_app_rdy         (mig_app_rdy),
    .c0_ddr4_app_wdf_data    (app_wdf_data),
    .c0_ddr4_app_wdf_wren    (app_wdf_wren),
    .c0_ddr4_app_wdf_end     (app_wdf_end),
    .c0_ddr4_app_wdf_mask    (app_wdf_mask),
    .c0_ddr4_app_wdf_rdy     (mig_wdf_rdy),
    .c0_ddr4_app_rd_data     (mig_rd_data),
    .c0_ddr4_app_rd_data_valid(mig_rd_valid),
    .c0_ddr4_app_rd_data_end (mig_rd_end),
    // DDR4 物理接口：网表内部已接 memory model，这里留空
    .c0_ddr4_act_n   (), .c0_ddr4_adr (), .c0_ddr4_ba  (), .c0_ddr4_bg  (),
    .c0_ddr4_cke     (), .c0_ddr4_odt (), .c0_ddr4_cs_n(), .c0_ddr4_ck_t(),
    .c0_ddr4_ck_c    (), .c0_ddr4_reset_n(),
    .c0_ddr4_dm_dbi_n(), .c0_ddr4_dq   (), .c0_ddr4_dqs_c(), .c0_ddr4_dqs_t(),
    .dbg_clk(), .dbg_bus()
  );

  // ==========================================================================
  //  监视：ui_clk 是否真的翻转
  // ==========================================================================
  int ui_edge = 0;
  always @(posedge ui_clk) ui_edge <= ui_edge + 1;

  // ==========================================================================
  //  AXI-Lite 主机
  // ==========================================================================
  task automatic axi_write(input [11:0] a, input [31:0] d);
    @(posedge clk);
    s_awaddr <= a; s_awvalid <= 1'b1;
    s_wdata  <= d; s_wstrb <= 4'hF; s_wvalid <= 1'b1;
    fork
      begin @(posedge clk); while (!s_awready) @(posedge clk); s_awvalid <= 1'b0; end
      begin @(posedge clk); while (!s_wready)  @(posedge clk); s_wvalid  <= 1'b0; end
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

  // ==========================================================================
  //  主流程
  // ==========================================================================
  logic [31:0] status, dbg0;
  int i;

  initial begin
    reset_n = 1'b0;
    mig_rst = 1'b1;
    repeat (40) @(posedge clk);
    reset_n = 1'b1;
    repeat (40) @(posedge clk);
    mig_rst = 1'b0;                     // 释放 MIG 复位（高有效）
    $display("[brd] resets released, waiting MIG calibration ...");

    // ---- 等 init_calib_complete（最多 500us 物理时间）----
    fork
      begin : wait_calib
        while (!init_calib) @(posedge clk200);
        $display("[brd] MIG init_calib_complete = 1  @%0t ns", $time);
      end
      begin : calib_timeout
        #500000;
        $display("[brd] MIG TIMEOUT: init_calib_complete still 0 after 500us");
        $display("[brd] ui_clk edges so far = %0d", ui_edge);
        $display("[brd] RESULT: MIG never calibrated => app_rdy stuck 0 => T_CLEAR would hang");
        $finish;
      end
    join_any
    disable calib_timeout;

    $display("[brd] ui_clk edges at calib = %0d", ui_edge);
    repeat (200) @(posedge clk);

    // ==========================================================================
    //  ★完整配置序列（原版只写了 CTRL=0/START，其余 22 个寄存器全是复位值 0）
    //    ⇒ REC_COUNT=0 / EVENT_OUT=0 / NUM_ENGINES=0 / CLEAR_LEN=0
    //    ⇒ 实测 START 后 tstate 走到 T_SCANQUANT(2) 就再也不动（poll 100 次全 2）
    //  照抄 tb_board_pl_xsim.sv:829-854 的上板配置，地址对齐。
    //  本轮先跑「空窗」：不加载事件（REC_COUNT=0），只验证配置正确后能走完全流程。
    // ==========================================================================
    $display("[brd] ---- configure IP (23 regs) ----");
    axi_write(12'h00C, 32'd1);              // WINDOW_ID
    axi_write(12'h010, 32'd10000);          // WINDOW_END_LO  (= 10 ms)
    axi_write(12'h014, 32'd0);              // WINDOW_END_HI
    axi_write(12'h018, 32'd10000);          // WINDOW_US（合法 5000/10000）
    axi_write(12'h024, 32'h0000_0022);      // FLAGS: LDR_ENABLE(bit1) + INPUT_BGR(bit5)
    axi_write(12'h068, 32'h0700_0000);      // EVENT_OUT_ADDR_LO
    axi_write(12'h06C, 32'd0);              // EVENT_OUT_ADDR_HI
    axi_write(12'h070, 32'h0740_0000);      // LDR_OUT_ADDR_LO
    axi_write(12'h074, 32'd0);              // LDR_OUT_ADDR_HI
    axi_write(12'h078, 32'h0100_0000);      // EVT_ADDR_LO
    axi_write(12'h07C, 32'd0);              // EVT_ADDR_HI
    axi_write(12'h080, 32'd0);              // REC_COUNT = 0（空窗）
    axi_write(12'h088, 32'h0800_0000);      // SCRATCH_A_LO（PL DDR 窗口）
    axi_write(12'h08C, 32'd0);              // SCRATCH_A_HI
    axi_write(12'h090, 32'h0809_2750);      // SCRATCH_B_LO
    axi_write(12'h094, 32'd0);              // SCRATCH_B_HI
    axi_write(12'h098, 32'h0200_0000);      // APS_ADDR_LO
    axi_write(12'h09C, 32'd0);              // APS_ADDR_HI
    axi_write(12'h0A0, 32'd3840);           // APS_STRIDE = 1280*3（720P BGR888）
    axi_write(12'h0A4, 32'h003C_00F0);      // ROI_XY = {y0=60, x0=240}
    axi_write(12'h0A8, 32'd4);              // NUM_ENGINES
    axi_write(12'h054, 32'd0);              // WATCHDOG 禁用
    axi_write(12'h10C, 32'd65536);          // CLEAR_LEN = 64 KB（小规模，便于跑快）
    axi_write(12'h100, 32'h0000_0001);      // CLEAR_CTRL: bit0 EN（窗口开始自动清本窗面）

    // ---- 读回关键配置自证 ----
    axi_read(12'h02C, status); $display("[brd]   ACCEPTED(readback)=%0d", status);
    axi_read(12'h034, status); $display("[brd]   ERROR_CODE=%0d", status);
    axi_read(12'h110, status); $display("[brd]   CLEAR_CYCLES=%0d", status);

    // ---- 跑窗 ----
    axi_write(12'h008, 32'h0);
    axi_read (12'h038, status);
    $display("[brd] before START: STATUS=0x%08h (bit7 DDR_READY=%0d)", status, status[7]);

    axi_write(12'h008, 32'h1);
    $display("[brd] START issued");

    // 400 次 × 每次约 100 ns ≈ 40 us，够清 64 KB（2048 拍 = 20.5 us）
    for (i = 0; i < 400; i++) begin
      // ★空窗走 absmax_quant 的 S_ZERO 快路径（写 75000 个 32B 零拍 = 750 us），
      //   只靠 axi_read 的耗时（~30 拍）采样密度太稀，会误判"卡死"。
      repeat (180) @(posedge clk);          // 每次 poll 间隔 ~200 拍 = 2 us
      axi_read(12'h038, status);
      axi_read(12'h0B0, dbg0);
      $display("[brd] poll %0d STATUS=0x%08h DDR_RDY=%0d DBG0=0x%08h tstate=%0d ui_edge=%0d",
               i, status, status[7], dbg0, (dbg0>>7)&3'h7, ui_edge);
      if (status[0] == 1'b0 && i > 2) begin
        $display("[brd] BUSY cleared => window finished");
        break;
      end
    end

    $display("[brd] ================ RESULT ================");
    $display("[brd] init_calib=%0d ui_clk_edges=%0d final tstate=%0d",
             init_calib, ui_edge, (dbg0>>7)&3'h7);
    if (((dbg0>>7)&3'h7) == 3'd6)
      $display("[brd] stuck in T_CLEAR(6) EVEN WITH MIG calibrated");
    else
      $display("[brd] tstate = %0d (left T_CLEAR)", (dbg0>>7)&3'h7);
    $display("[brd] ==========================================");
    $finish;
  end

  initial begin
    #3000000;
    $display("[brd] GLOBAL TIMEOUT (3ms)");
    $finish;
  end

endmodule
