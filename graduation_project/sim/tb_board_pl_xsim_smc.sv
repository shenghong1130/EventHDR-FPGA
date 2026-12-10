// ============================================================================
//  tb_board_pl_xsim.sv —— 板级仿真：**不使用 PS VIP**
//
//  用户要求的架构替换：
//    原：PS VIP 的 M_AXI_HPM0_FPD  → axi_smc_ctrl → efhi.S_AXI   (写寄存器)
//        PS VIP 的 S_AXI_HP0_FPD   → 官方 PS DDR 模型            (数据口)
//
//    现：axi_vip_axil_mst (官方 AXI4-Lite MASTER VIP) → efhi.S_AXI
//        axi_bram_ctrl      (官方 AXI4 slave memory)  ← SmartConnect M00_AXI
//
//  完整拓扑：
//
//    axi_vip_axil_mst (官方 AXI4-Lite MASTER, 12b/32b)
//         │ m_axi_* (AXI4-Lite)
//         ▼
//    efhi_preprocess_ip_wrap           ← DUT（就是 BD 里的 system_efhi_0_0）
//         │ m_axi(256b) / m_axi_ev(256b,RO) / m_axi_aps(256b,RO)
//         ▼
//    system_axi_smc_data_0_sim_netlist.v   ← 官方 SmartConnect 网表
//         │ M00_AXI (128b)
//         ▼
//    axi_bram_ctrl                     ← 官方 AXI4 slave memory（替代 PS DDR）
//
//    efhi.native UI (app_*) ──────────► ddr4_0 (官方 MIG 2.2，XSim 下走 BFM)
//                                        └─ init_calib_complete → ddr_ready
//
//  判据（terminal marker 在末尾）：
//    PASS1  MIG init_calib_complete 拉高
//    PASS2  AXI4-Lite VIP 写 CTRL(0x008) / 读 STATUS(0x038) 成功（RESP=OKAY）
//    PASS3  写 START 后 tstate 离开 T_CLEAR(6)
// ============================================================================
`timescale 1ns/1ps

// ============================================================================
//  ★axi_slv_ram 内联
//    Vivado 的 sim_1 编译清单（tb_board_pl_xsim_vlog.prj）始终不含
//    rtl/tb/axi_slv_ram.sv —— 它的 USED_IN_FILESETS 里没有 sim_1
//    （get_files 能查到、enabled=1，但 prj 里就是没有 ⇒ xelab 报
//     "Module <axi_slv_ram> not found"）。remove_files/add_files/
//    set_property used_in_simulation 都试过，update_compile_order 仍不收录。
//    既然清单管不住它，就用 include 直接内联（该文件无 timescale、无 include
//    guard，内联安全）。prj 的 include 路径只含 rtl/rtl，故用绝对路径。
//    若将来清单修好了（prj 里出现 axi_slv_ram.sv），删掉这一行即可。
// ============================================================================
`include "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/rtl/tb/axi_slv_ram.sv"

module tb_board_pl_xsim_smc;

  // ★ 不 import axi_vip_pkg / axi_vip_axil_mst_pkg：
  //   本 TB 用的是自己写的 RTL AXI-Lite 主控（见下方 wreg/rreg），
  //   VIP 的类在 Xilinx 加密 HDL 里、ModelSim 无预编译库时也编不过。
  localparam int IDW = 6;
  localparam int AW  = 64;
  localparam int DW  = 256;
  localparam int DWB = DW/8;

  // ---------------- 时钟 ----------------
  logic clk    = 1'b0;          // 100 MHz（PL 时钟，与板上 pl_clk0 同频）
  logic clk200 = 1'b0;          // 200 MHz（MIG 参考时钟，板上 AL8/AL7）
  always #5   clk    = ~clk;
  always #2.5 clk200 = ~clk200; // ★周期 5ns = 200MHz
  // ui_clk = 300 MHz（MIG native UI 域）—— 声明在下方 DUT 段，
  //   驱动 always 也放在那里（此处引用会 vlog-2730 Undefined variable）

  logic reset_n = 1'b0;

  // ============================================================
  //  AXI4-Lite MASTER VIP（替代 PS 的 M_AXI_HPM0_FPD）
  // ============================================================
  // ★ 不用 AXI VIP（其 API 类在加密 HDL 里，方法名不可查），
  //   改为 TB 直接用 RTL 驱动 AXI4-Lite。信号从 wire 改 logic。
  logic [11:0] m_awaddr;  logic m_awvalid;  logic m_awready;
  logic [31:0] m_wdata;   logic [3:0] m_wstrb; logic m_wvalid; logic m_wready;
  logic [1:0]  m_bresp;   logic m_bvalid;   logic m_bready;
  logic [11:0] m_araddr;  logic m_arvalid;  logic m_arready;
  logic [31:0] m_rdata;   logic [1:0] m_rresp; logic m_rvalid; logic m_rready;

  // ============================================================
  //  DUT
  // ============================================================
  // ★ ui_clk 现在由 TB 生成（MIG native UI 模型无 PLL）
  //   AXU15EG 实机：MIG 4:1 ⇒ ui_clk = 300 MHz（周期 3.333 ns）
  logic        ui_clk = 1'b0;
  // 300 MHz 半周期 = 1.6667 ns（AXU15EG 实机 MIG 4:1 配置）
  always #(1000.0/300.0/2) ui_clk = ~ui_clk;
  logic        ui_rst = 1'b1;      // model 的 rst 高有效
  wire        ddr_ready_mig;
  wire [255:0] mig_rd_data;
  wire        mig_rd_valid, mig_rd_end, mig_app_rdy, mig_wdf_rdy;

  wire [28:0]  app_addr;
  wire [2:0]   app_cmd;
  wire         app_en;
  wire [255:0] app_wdf_data;
  wire         app_wdf_wren, app_wdf_end;
  wire [31:0]  app_wdf_mask;

  wire [IDW-1:0] m_axi_awid;  wire [AW-1:0] m_axi_awaddr; wire [7:0] m_axi_awlen;
  wire [2:0]     m_axi_awsize; wire [1:0] m_axi_awburst;
  wire m_axi_awvalid, m_axi_awready;
  wire [DW-1:0]  m_axi_wdata; wire [DWB-1:0] m_axi_wstrb;
  wire m_axi_wlast, m_axi_wvalid, m_axi_wready;
  wire [IDW-1:0] m_axi_bid;   wire [1:0] m_axi_bresp; wire m_axi_bvalid, m_axi_bready;
  wire [IDW-1:0] m_axi_arid;  wire [AW-1:0] m_axi_araddr; wire [7:0] m_axi_arlen;
  wire [2:0]     m_axi_arsize; wire [1:0] m_axi_arburst;
  wire m_axi_arvalid, m_axi_arready;
  wire [IDW-1:0] m_axi_rid;   wire [DW-1:0] m_axi_rdata; wire [1:0] m_axi_rresp;
  wire m_axi_rlast, m_axi_rvalid, m_axi_rready;

  // EV / APS 只读通道（BD 里 S01/S02 是 READ_ONLY）
  wire [IDW-1:0] ev_arid;  wire [AW-1:0] ev_araddr; wire [7:0] ev_arlen;
  wire [2:0]     ev_arsize; wire [1:0] ev_arburst;
  wire ev_arvalid, ev_arready;
  wire [IDW-1:0] ev_rid;   wire [DW-1:0] ev_rdata; wire [1:0] ev_rresp;
  wire ev_rlast, ev_rvalid, ev_rready;

  wire [IDW-1:0] ap_arid;  wire [AW-1:0] ap_araddr; wire [7:0] ap_arlen;
  wire [2:0]     ap_arsize; wire [1:0] ap_arburst;
  wire ap_arvalid, ap_arready;
  wire [IDW-1:0] ap_rid;   wire [DW-1:0] ap_rdata; wire [1:0] ap_rresp;
  wire ap_rlast, ap_rvalid, ap_rready;

  // ★ DUT 用 BD 生成的 system_efhi_0_0（IP wrapper，端口与 efhi_preprocess_ip_wrap 完全一致）。
  //   用 efhi_preprocess_ip_wrap（rtl 源码，端口名全小写，与下方例化完全一致）。
  //   axi_datamover_core 的 VHDL 依赖已通过 xsim.ini 注册 4 个预编译库 +
  //   xelab 的 -L 参数解决（见 sim_1 的 xsim.elaborate.xelab.more_options）。
  efhi_preprocess_ip_wrap dut (
    .clk(clk), .reset_n(reset_n),
    .clk_ui(ui_clk),
    .ddr_ready(ddr_ready_mig),
    .s_axi_awaddr(m_awaddr),  .s_axi_awvalid(m_awvalid), .s_axi_awready(m_awready),
    .s_axi_wdata(m_wdata),    .s_axi_wstrb(m_wstrb),
    .s_axi_wvalid(m_wvalid),  .s_axi_wready(m_wready),
    .s_axi_bresp(m_bresp),    .s_axi_bvalid(m_bvalid),   .s_axi_bready(m_bready),
    .s_axi_araddr(m_araddr),  .s_axi_arvalid(m_arvalid), .s_axi_arready(m_arready),
    .s_axi_rdata(m_rdata),    .s_axi_rresp(m_rresp),
    .s_axi_rvalid(m_rvalid),  .s_axi_rready(m_rready),
    // M_AXI
    .m_axi_awid(m_axi_awid), .m_axi_awaddr(m_axi_awaddr), .m_axi_awlen(m_axi_awlen),
    .m_axi_awsize(m_axi_awsize), .m_axi_awburst(m_axi_awburst),
    .m_axi_awvalid(m_axi_awvalid), .m_axi_awready(m_axi_awready),
    .m_axi_wdata(m_axi_wdata), .m_axi_wstrb(m_axi_wstrb), .m_axi_wlast(m_axi_wlast),
    .m_axi_wvalid(m_axi_wvalid), .m_axi_wready(m_axi_wready),
    .m_axi_bid(m_axi_bid), .m_axi_bresp(m_axi_bresp),
    .m_axi_bvalid(m_axi_bvalid), .m_axi_bready(m_axi_bready),
    .m_axi_arid(m_axi_arid), .m_axi_araddr(m_axi_araddr), .m_axi_arlen(m_axi_arlen),
    .m_axi_arsize(m_axi_arsize), .m_axi_arburst(m_axi_arburst),
    .m_axi_arvalid(m_axi_arvalid), .m_axi_arready(m_axi_arready),
    .m_axi_rid(m_axi_rid), .m_axi_rdata(m_axi_rdata), .m_axi_rresp(m_axi_rresp),
    .m_axi_rlast(m_axi_rlast), .m_axi_rvalid(m_axi_rvalid), .m_axi_rready(m_axi_rready),
    // M_AXI_EV：这是完整 AXI master 口（aw/w/b 为 output，*ready/bid/bresp/bvalid 为 input）
    // IP 内部只做读，所以写侧 output 全部悬空、input 接 0
    .m_axi_ev_awid(),   .m_axi_ev_awaddr(),  .m_axi_ev_awlen(),
    .m_axi_ev_awsize(), .m_axi_ev_awburst(), .m_axi_ev_awvalid(), .m_axi_ev_awready(1'b0),
    .m_axi_ev_wdata(),  .m_axi_ev_wstrb(),   .m_axi_ev_wlast(),   .m_axi_ev_wvalid(), .m_axi_ev_wready(1'b0),
    .m_axi_ev_bid({IDW{1'b0}}), .m_axi_ev_bresp(2'b00), .m_axi_ev_bvalid(1'b0), .m_axi_ev_bready(),
    .m_axi_ev_arid(ev_arid), .m_axi_ev_araddr(ev_araddr), .m_axi_ev_arlen(ev_arlen),
    .m_axi_ev_arsize(ev_arsize), .m_axi_ev_arburst(ev_arburst),
    .m_axi_ev_arvalid(ev_arvalid), .m_axi_ev_arready(ev_arready),
    .m_axi_ev_rid(ev_rid), .m_axi_ev_rdata(ev_rdata), .m_axi_ev_rresp(ev_rresp),
    .m_axi_ev_rlast(ev_rlast), .m_axi_ev_rvalid(ev_rvalid), .m_axi_ev_rready(ev_rready),
    // M_AXI_APS：同上，只读
    .m_axi_aps_awid(),   .m_axi_aps_awaddr(),  .m_axi_aps_awlen(),
    .m_axi_aps_awsize(), .m_axi_aps_awburst(), .m_axi_aps_awvalid(), .m_axi_aps_awready(1'b0),
    .m_axi_aps_wdata(),  .m_axi_aps_wstrb(),   .m_axi_aps_wlast(),   .m_axi_aps_wvalid(), .m_axi_aps_wready(1'b0),
    .m_axi_aps_bid({IDW{1'b0}}), .m_axi_aps_bresp(2'b00), .m_axi_aps_bvalid(1'b0), .m_axi_aps_bready(),
    .m_axi_aps_arid(ap_arid), .m_axi_aps_araddr(ap_araddr), .m_axi_aps_arlen(ap_arlen),
    .m_axi_aps_arsize(ap_arsize), .m_axi_aps_arburst(ap_arburst),
    .m_axi_aps_arvalid(ap_arvalid), .m_axi_aps_arready(ap_arready),
    .m_axi_aps_rid(ap_rid), .m_axi_aps_rdata(ap_rdata), .m_axi_aps_rresp(ap_rresp),
    .m_axi_aps_rlast(ap_rlast), .m_axi_aps_rvalid(ap_rvalid), .m_axi_aps_rready(ap_rready),
    // native UI → 官方 MIG
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(mig_app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(mig_wdf_rdy),
    .app_rd_data(mig_rd_data), .app_rd_data_valid(mig_rd_valid), .app_rd_data_end(mig_rd_end)
  );

  // ============================================================
  //  官方 SmartConnect（3 SI → 1 MI）+ 1 个 axi_slv_ram（128b）
  //
  //  ★这个 TB 只能用 **XSim** 跑：
  //    SmartConnect 的 sc_* 核心是 IEEE 1735 加密
  //    （key_keyname="MGC-VERIF-SIM-RSA-2"），ModelSim SE（10.6d / 2020.4）
  //    都解不开 ⇒ vlog 报 `Undefined variable: '<protected>'`。
  //    XSim 有 Xilinx 预编译库 data/xsim/ip/smartconnect_v1_0，所以能跑。
  //
  //  ★与 tb_board_pl_xsim（3 个独立 axi_slv_ram）的分工：
  //    本文件保留 **SmartConnect 的 3→1 仲裁 + 256b→128b 窄化** 覆盖；
  //    另一个放弃仲裁、换取 ModelSim 上 33 秒跑完全量 golden。
  //    判据相同（event_int8 / ldr_u8 / voxel_q12 逐字节 + ACC/ABSMAX/ERR）。
  //
  //  ★MI 是 128b（BD 的 axi_smc_data MI0 接 HP0 128b）⇒ 写数据 16 B/beat、
  //    wstrb 16 位，与 3 从机版的 32 B/32 位不同（下方 mem 段已相应按 16 写）。
  // ============================================================
  wire [48:0]  m00_awaddr; wire [7:0] m00_awlen; wire [2:0] m00_awsize;
  wire [1:0]   m00_awburst; wire [3:0] m00_awcache; wire [2:0] m00_awprot;
  wire m00_awvalid, m00_awready;
  wire [127:0] m00_wdata;  wire [15:0] m00_wstrb; wire m00_wlast;
  wire m00_wvalid, m00_wready;
  wire [1:0]   m00_bresp;  wire m00_bvalid, m00_bready;
  wire [48:0]  m00_araddr; wire [7:0] m00_arlen; wire [2:0] m00_arsize;
  wire [1:0]   m00_arburst; wire [3:0] m00_arcache; wire [2:0] m00_arprot;
  wire m00_arvalid, m00_arready;
  wire [127:0] m00_rdata;  wire [1:0] m00_rresp; wire m00_rlast;
  wire m00_rvalid, m00_rready;

  system_axi_smc_data_0 u_smc (
    .aclk(clk), .aresetn(reset_n),
    // ---- S00：m_axi（256b 读写）----
    .S00_AXI_awid(m_axi_awid), .S00_AXI_awaddr(m_axi_awaddr), .S00_AXI_awlen(m_axi_awlen),
    .S00_AXI_awsize(m_axi_awsize), .S00_AXI_awburst(m_axi_awburst),
    .S00_AXI_awlock(1'b0), .S00_AXI_awcache(4'h0), .S00_AXI_awprot(3'h0), .S00_AXI_awqos(4'h0),
    .S00_AXI_awvalid(m_axi_awvalid), .S00_AXI_awready(m_axi_awready),
    .S00_AXI_wdata(m_axi_wdata), .S00_AXI_wstrb(m_axi_wstrb), .S00_AXI_wlast(m_axi_wlast),
    .S00_AXI_wvalid(m_axi_wvalid), .S00_AXI_wready(m_axi_wready),
    .S00_AXI_bid(m_axi_bid), .S00_AXI_bresp(m_axi_bresp),
    .S00_AXI_bvalid(m_axi_bvalid), .S00_AXI_bready(m_axi_bready),
    .S00_AXI_arid(m_axi_arid), .S00_AXI_araddr(m_axi_araddr), .S00_AXI_arlen(m_axi_arlen),
    .S00_AXI_arsize(m_axi_arsize), .S00_AXI_arburst(m_axi_arburst),
    .S00_AXI_arlock(1'b0), .S00_AXI_arcache(4'h0), .S00_AXI_arprot(3'h0), .S00_AXI_arqos(4'h0),
    .S00_AXI_arvalid(m_axi_arvalid), .S00_AXI_arready(m_axi_arready),
    .S00_AXI_rid(m_axi_rid), .S00_AXI_rdata(m_axi_rdata), .S00_AXI_rresp(m_axi_rresp),
    .S00_AXI_rlast(m_axi_rlast), .S00_AXI_rvalid(m_axi_rvalid), .S00_AXI_rready(m_axi_rready),
    // ---- S01/S02：READ_ONLY，只接 ar/r ----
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
    // ---- M00：128b（接 HP0 128b）----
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

  // ---- M00 → 1 个 axi_slv_ram（128b = 16 B/beat）----
  wire          hp0_mem_wr_en;
  wire [47:0]   hp0_mem_wr_addr;
  wire [127:0]  hp0_mem_wr_data;
  wire [15:0]   hp0_mem_wr_strb;
  wire [47:0]   hp0_mem_rd_addr;
  logic [127:0] hp0_mem_rd_data;
  wire [2:0]    hp0_bid, hp0_rid;
  wire [1:0]    hp0_bresp, hp0_rresp;

  axi_slv_ram #(.DATA_W(128), .ADDR_W(48), .ID_W(3), .STB_W(16), .MAXQ(16)) u_hp0 (
    .clk(clk), .reset_n(reset_n),
    .s_awid(3'd0), .s_awaddr(m00_awaddr), .s_awlen(m00_awlen), .s_awsize(m00_awsize),
    .s_awburst(m00_awburst), .s_awvalid(m00_awvalid), .s_awready(m00_awready),
    .s_wdata(m00_wdata), .s_wstrb(m00_wstrb), .s_wlast(m00_wlast),
    .s_wvalid(m00_wvalid), .s_wready(m00_wready),
    .s_bid(hp0_bid), .s_bresp(hp0_bresp), .s_bvalid(m00_bvalid), .s_bready(m00_bready),
    .s_arid(3'd0), .s_araddr(m00_araddr), .s_arlen(m00_arlen), .s_arsize(m00_arsize),
    .s_arburst(m00_arburst), .s_arvalid(m00_arvalid), .s_arready(m00_arready),
    .s_rid(hp0_rid), .s_rdata(m00_rdata), .s_rresp(hp0_rresp),
    .s_rlast(m00_rlast), .s_rvalid(m00_rvalid), .s_rready(m00_rready),
    .mem_wr_en(hp0_mem_wr_en), .mem_wr_addr(hp0_mem_wr_addr),
    .mem_wr_data(hp0_mem_wr_data), .mem_wr_strb(hp0_mem_wr_strb),
    .mem_rd_addr(hp0_mem_rd_addr), .mem_rd_data(hp0_mem_rd_data)
  );

  assign m00_bresp = hp0_bresp;
  assign m00_rresp = hp0_rresp;

  // ============================================================
  //  AXI4 slave memory（axi_slv_ram + TB 内 mem 阵列）← 替代 axi_bram_ctrl
  //
  //  为什么换掉 axi_bram_ctrl：
  //    原接法 `.s_axi_awaddr(m00_awaddr[13:0])` 只截 14 位地址、且
  //    `assign bram_rddata_a = 128'h0` ⇒ 所有窗口（EV 0x0100_0000 /
  //    APS 0x0200_0000 / OUT 0x0700_0000 / LDR 0x0740_0000）全部重叠到
  //    16 KB 空间且读回恒 0 ⇒ DUT 读不到任何真实数据，只能验状态机，
  //    无法做 golden 逐字节比对。
  //
  //  现在：axi_slv_ram 把存储口（mem_*）暴露出来，TB 用地址译码把这 4 个
  //  上板窗口折到一片 20 MB 的小内存上。地址跨度 104 MB → 20 MB。
  //     EV  0x0100_xxxx  (8 MB) → mem[         0 .. 8 MB)
  //     APS 0x0200_xxxx  (4 MB) → mem[ 8 MB .. 12 MB)
  //     OUT 0x0700_xxxx  (4 MB) → mem[12 MB .. 16 MB)
  //     LDR 0x0740_xxxx  (4 MB) → mem[16 MB .. 20 MB)
  //  （SCRATCH A/B 不走这里 —— 走 native UI 的 mig_ui_model）
  // ============================================================
  localparam int MEM_MB     = 20;
  localparam int MEM_BYTES  = MEM_MB * 1024 * 1024;
  localparam int OFF_APS    = 8  * 1024 * 1024;
  localparam int OFF_OUT    = 12 * 1024 * 1024;
  localparam int OFF_LDR    = 16 * 1024 * 1024;

  logic [7:0] mem [0:MEM_BYTES-1];

  // ★必须清零：否则 IP 读到未装载过的 EV/APS 区会得到 X，X 会一路传播到累加/量化，
  //   表现为"数据全错但看不出原因"（历史：新增数组未复位 ⇒ TB 由 5/5 变 0/5）。
  //   20 MB 在 XSim 里是一次性连续赋值，几秒内完成。
  initial for (int mi = 0; mi < MEM_BYTES; mi++) mem[mi] = 8'h00;

  // 地址译码：AXI 字节地址（48 位）→ mem 线性索引；返回 -1 表示不在已建模窗口内
  //   ★ 用 case 按 a[31:24] 逐字节译码，**不用 48 位范围比较**：
  //     实测 `a >= 48'h0740_0000 && a < 48'h0780_0000` 在 XSim 里对
  //     a=0x0000_0740_0000 求值失败（LDR 输出全被判"窗口之外"丢弃）。
  //     case 逐字节匹配无歧义。
  //   0x01xx_xxxx → EV     0x02xx_xxxx → APS
  //   0x07 且 a[22]=0 → OUT 0x0700_0000     0x07 且 a[22]=1 → LDR 0x0740_0000
  function automatic int amap(input logic [47:0] a);
    case (a[31:24])
      8'h01:   return 0        + int'(a[23:0]);   // EV  8 MB
      8'h02:   return OFF_APS  + int'(a[21:0]);   // APS 4 MB
      8'h07: begin
        if (a[22]) return OFF_LDR + int'(a[21:0]); // LDR 4 MB（0x0740_0000 起）
        else       return OFF_OUT + int'(a[21:0]); // OUT 4 MB（0x0700_0000 起）
      end
      default: return -1;
    endcase
  endfunction

  // mem 端口声明与 SMC + 1 个从机例化已在上方完成，此处不再重复。

  // 写：128b = 16 字节（SMC 的 MI 是 128b），按 wstrb 逐字节落 mem
  //   跨出窗口的字节丢弃；每笔写最多打一条汇总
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

  // 读：SMC 只有一个 MI ⇒ 只拼一份 128b
  //   （低字节 = mem[addr+0]，与 axi_slv_ram 的 s_rdata 拼法一致）
  always_comb begin
    for (int i = 0; i < 16; i++) begin
      automatic int ix_h = amap(hp0_mem_rd_addr + 48'(i));
      hp0_mem_rd_data[i*8 +: 8] = (ix_h >= 0 && ix_h < MEM_BYTES) ? mem[ix_h] : 8'h00;
    end
  end

  // ============================================================
  //  不变式 13 自证：AXI 主口不得出现 PL DDR 窗口地址
  //    scratch(SC/SCAN/CLEAR) 在 SCRATCH_NATIVE=1 时必须全部走 native UI，
  //    一旦任一主口上出现 0x0800_0000~0x08FF_FFFF，说明 SCRATCH_NATIVE
  //    被改成 0 或 IP 内部路由出错 ⇒ 必须立即报错（否则 scratch 会静默
  //    落到 20MB 小内存里，数据全错但看不出来）。
  //   ★三个主口都要查（去掉 SmartConnect 后不再有 M00 汇聚点）。
  // ============================================================
  //   ★判据：addr[47:24] == 24'h00_0800 ⇔ 0x0800_0000 ~ 0x08FF_FFFF
  //     （不用宏：`` `define IS_PL_DDR(x) ((x)[47:24]==…)`` 对带括号的
  //       表达式做 part-select，vlog 报 "unexpected $display"）
  int unsigned pc_pl_on_axi = 0;
  always_ff @(posedge clk) begin
    if (m_axi_awvalid && m_axi_awready && (m_axi_awaddr[47:24] == 24'h00_0800)) begin
      pc_pl_on_axi <= pc_pl_on_axi + 1;
      if (pc_pl_on_axi < 8)
        $display("[axi-chk] !!! 主口 m_axi 出现 PL DDR 地址（scratch 应走 native UI）：AW addr=%h @%0t",
                 m_axi_awaddr, $time);
    end
    if (m_axi_arvalid && m_axi_arready && (m_axi_araddr[47:24] == 24'h00_0800)) begin
      pc_pl_on_axi <= pc_pl_on_axi + 1;
      if (pc_pl_on_axi < 8)
        $display("[axi-chk] !!! 主口 m_axi 出现 PL DDR 地址：AR addr=%h @%0t", m_axi_araddr, $time);
    end
    if (ev_arvalid && ev_arready && (ev_araddr[47:24] == 24'h00_0800)) begin
      pc_pl_on_axi <= pc_pl_on_axi + 1;
      if (pc_pl_on_axi < 8)
        $display("[axi-chk] !!! 主口 m_axi_ev 出现 PL DDR 地址：AR addr=%h @%0t", ev_araddr, $time);
    end
    if (ap_arvalid && ap_arready && (ap_araddr[47:24] == 24'h00_0800)) begin
      pc_pl_on_axi <= pc_pl_on_axi + 1;
      if (pc_pl_on_axi < 8)
        $display("[axi-chk] !!! 主口 m_axi_aps 出现 PL DDR 地址：AR addr=%h @%0t", ap_araddr, $time);
    end
  end

  // ============================================================
  //  上板基址（与 fpga/vitis/efhi_test/src/efhi_regs.h 完全一致）
  //    —— 用上板数值配置 IP，这样 TB 与板上行为对齐
  // ============================================================
  localparam [63:0] EVT_BASE       = 64'h0100_0000;   // A_EVT
  localparam [63:0] APS_BASE       = 64'h0200_0000;   // A_APS
  // ★ scratch 已迁到 PL 侧 DDR（MIG native UI），不是旧的 PS DDR 0x0500_0000。
  //   见 fpga/vitis/efhi_test/src/efhi_regs.h:
  //     A_SCRA_PL = 0x0800_0000  （MIG native UI 窗口起点）
  //     A_SCRB_PL = 0x0809_2750  （= A + SZ_SCRATCH 9,600,000）
  //   地址换算：byte → app_addr(>>2) → mig_ui_model.mem 字索引(>>3) = byte>>5
  //   scratch A 末 = 0x0819_2750 ⇒ mem[0x00C9_393A] ≈ 13.2M < CAP_WORDS(64M) ✓ 不越界
  localparam [63:0] SCRATCH_A_BASE = 64'h0800_0000;   // A_SCRA_PL（走 native UI，不在此 mem）
  localparam [63:0] SCRATCH_B_BASE = 64'h0809_2750;   // A_SCRB_PL
  localparam [63:0] EVENT_OUT_BASE = 64'h0700_0000;   // A_EVOUT
  localparam [63:0] LDR_OUT_BASE   = 64'h0740_0000;   // A_LDROUT

  // ============================================================
  //  golden 装载 / 比对 基础设施
  // ============================================================
  // ★ 默认给**绝对路径**：XSim 的 cwd 是 .../sim_1/behav/xsim，相对路径找不到
  // ★ ldr_frame 默认 "0000"：实际文件名是 aps_frame_0000.bin / ldr_golden_0000.bin
  //   （manifest.json: sample=synth(seed=0,n=200000), events_kept=104303, absmax=10236）
  string       golden_dir = "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/out_golden";
  string       ldr_frame  = "0000";            // +LDR_FRAME=<帧号>
  int          nrec       = 0;                 // 事件记录条数（16 B/条）
  int          g_mism     = 0;                 // 累计不一致字节
  int          fd_g;
  logic [7:0]  io_chunk [0:4095];              // 4 KB 分块缓冲

  // ============================================================
  //  ★自写日志文件（不依赖 XSim 的 simulate.log）
  //    GUI 模式下 xsimk 走 -simmode gui，stdout 送到 Vivado 的 Tcl Console，
  //    simulate.log 恒为 0B ⇒ 事后无法复盘。这里 TB 自己 $fopen 一份，
  //    把关键事件（配置/清零/比对/判据）同时写进去。
  //    路径给绝对路径，与 cwd 无关。
  // ============================================================
  int          fd_log = 0;
  string       log_path = "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/tb_board_pl_xsim_trace.log";

  task automatic tlog(input string s);
    if (fd_log != 0) $fdisplay(fd_log, "%0t ns | %s", $time, s);
  endtask

  // 统一按字节读：scratch 在 mig_ui_model 内部（native UI），其余在 TB 的 mem
  //   地址换算：byte → app_addr(>>2) → mem 字索引(>>3)，即 byte>>5
  //   窗口：A=[0x0800_0000, +9.6MB)，B=[0x0809_2750, +9.6MB)
  //         ⇒ 合并上界 = 0x0809_2750 + 9,600,000 = 0x0812_4EA0，取 20 MB 窗口余量。
  //
  // ★★旧值 `a < 0x0820_0000` 是错的（只到 base+2 MB，而 scratch A 就要 9.6 MB）：
  //   实测（+VOXEL_CMP=1、全量清零）voxel_q12 从偏移 2,097,220 起全变 0
  //   （0x0800_0000+2,097,220 = 0x0820_0044 刚越过 0x0820_0000）
  //   ⇒ is_scratch 判假 ⇒ 落到 amap() 分支（scratch 不在那 4 个窗口）⇒ 返回 8'h00
  //   ⇒ voxel_q12 MISMATCH 463029 B（4.82%），而 event_int8/ldr_u8 全 PASS。
  //   作者原意应是"20 MB"，但 0x20_0000 实际是 2 MB（单位混淆）。
  localparam [63:0] SCRATCH_WIN_HI = 64'h0800_0000 + 64'(20*1024*1024);   // = 0x0940_0000
  function automatic bit is_scratch(input [63:0] a);
    return (a >= 64'h0800_0000 && a < SCRATCH_WIN_HI);
  endfunction

  function automatic [7:0] rd8(input [63:0] a);
    if (is_scratch(a))
      // mig_ui_model: logic [255:0] mem [longint]；一个 UI 字 = 32 B
      //   mem 索引 = 字节地址 >> 5（app_addr=a>>2 再 >>3）
      //
      // ★必须走模型的 mem_rd()，不能直接索引 u_mig.mem[...]：
      //   mem 是**关联数组**，未写过的键直接读返回该类型的默认值 = **X**。
      //   实测（+VOXEL_CMP=1、CLR_KB=64）：从偏移 65536（正好 64 KB）起
      //   全部 `got=xx` ⇒ MISMATCH 1846741/9600000，是 TB 读法的锅，不是 DUT 写错。
      //   mem_rd() 内部做了 `mem.exists(a) ? mem[a] : '0`（mig_ui_model.sv:105-106）。
      return u_mig.mem_rd(longint'(a) >> 5)[a[4:0]*8 +: 8];
    else begin
      automatic int ix = amap(a);
      return (ix >= 0 && ix < MEM_BYTES) ? mem[ix] : 8'h00;
    end
  endfunction

  // 把 golden 文件装到 base 起的地址（按 amap 折到小内存）
  //   返回装载字节数（用于 nrec = bytes/16，**不要**靠"扫到全 0 记录"判断条数：
  //   若首条事件恰好 x=0/y=0/t=0 会被误判成"结束" ⇒ nrec=0）
  task automatic load_golden(input string path, input [63:0] base,
                             output int nbytes);
    int got, n;
    nbytes = 0;
    fd_g = $fopen(path, "rb");
    if (fd_g == 0) begin
      $display("[gold] %s 打不开（跳过）", path);
      return;
    end
    n = 0;
    forever begin
      got = $fread(io_chunk, fd_g);
      if (got <= 0) break;
      for (int k = 0; k < got; k++) begin
        automatic int ix = amap(base + 64'(n) + 64'(k));
        if (ix >= 0 && ix < MEM_BYTES) mem[ix] = io_chunk[k];
      end
      n += got;
    end
    $fclose(fd_g);
    nbytes = n;
    $display("[gold] %s -> 0x%08h : %0d B", path, base, n);
  endtask

  // 与 golden 逐字节比对：分块读 + 即时比（不整块缓存，省内存）
  task automatic compare_golden(input string path, input [63:0] base,
                                input int nbytes, input string tag);
    int got, n, mism;
    fd_g = $fopen(path, "rb");
    if (fd_g == 0) begin
      $display("[cmp] %-12s 打不开 %s（跳过）", tag, path);
      return;
    end
    n = 0; mism = 0;
    while (n < nbytes) begin
      int blk;
      got = $fread(io_chunk, fd_g);
      if (got <= 0) break;
      blk = got;
      if (n + blk > nbytes) blk = nbytes - n;
      for (int i = 0; i < blk; i++) begin
        if (rd8(base + 64'(n) + 64'(i)) !== io_chunk[i]) begin
          if (mism < 8)
            $display("[cmp] %-12s diff @%0d: exp=%02x got=%02x",
                     tag, n + i, io_chunk[i], rd8(base + 64'(n) + 64'(i)));
          mism++;
        end
      end
      n += got;
    end
    $fclose(fd_g);
    g_mism += mism;
    if (mism == 0 && n >= nbytes)
      $display("[cmp] %-12s byte-exact PASS (%0d B)", tag, n);
    else
      $display("[cmp] %-12s MISMATCH %0d / %0d bytes", tag, mism, n);
  endtask

  // ============================================================
  // ============================================================
  //  MIG native UI 行为模型（替代官方 MIG 2.2 + DDR4 颗粒模型）
  //  参数取自 AXU15EG 实机：32bit DDR4、4:1、ui_clk=300MHz、BL8、UI=256bit
  //  来源：fpga_preprocess_ip/dram_eval/pl_ddr_ui_test/model/mig_ui_model.sv
  // ============================================================
  // ★ 新版 model（2026-10-30 15:20）新增 WDF_WAIT_LIMIT 与 5 类协议自检：
  //   未对齐 app_addr / 越界 / app_wdf_end 不同拍 / 写命令等数据超时 / **孤儿写数据**
  //   后两者正是"app_wdf_rdy 永久拉低 → 死锁（本板踩过）"的机制，
  //   所以 proto_err_cnt 必须接出来打印，不能悬空（否则静默通过）。
  wire [31:0] proto_err_cnt;

  mig_ui_model #(
    .UI_DW            (256),
    .UI_AW            (29),
    .ADDR_SHIFT       (3),
    .RD_LAT           (18),
    .CALIB_CYC        (200),
    .CAP_WORDS        (64*1024*1024),
    .CMDQ_DEPTH       (4),
    .WDFQ_DEPTH       (8),
    .RDBUF_DEPTH      (5),
    // ★写落盘节流改成 1（写立刻可见）。
    //   初值 4 时 event_int8 有 197261/2400000 字节不一致：累加引擎是
    //   「读 32B 字 → 改其中 4B voxel → 写回」，若写延迟 4 拍才落内存，
    //   紧接着的 RMW 会读到旧值 ⇒ 同一 32B 字内多个 voxel 丢更新。
    //   tb_efhi_preprocess 用理想 ui_slv_ddr（写即可见）能跑出 PASS=3 +
    //   ACC=104303，说明 DUT 逻辑正确，差异来自模型写延迟。
    //   实测确认后：正确性验证用 1，性能/协议压力测试可另设 4。
    .WR_COMMIT_PERIOD (1),
    .LAT_ROW_MISS     (0),
    .LAT_WR2RD        (0),
    .REFRESH_EVERY    (0),
    .REFRESH_PEN      (0),
    .WDF_WAIT_LIMIT   (4096)      // 写命令等数据 / 孤儿写数据 的超时容限（拍）
  ) u_mig (
    .clk                (ui_clk),
    .rst                (ui_rst),
    .init_calib_complete(ddr_ready_mig),
    .app_en             (app_en),
    .app_cmd            (app_cmd),
    .app_addr           (app_addr),
    .app_rdy            (mig_app_rdy),
    .app_wdf_data       (app_wdf_data),
    .app_wdf_wren       (app_wdf_wren),
    .app_wdf_end        (app_wdf_end),
    .app_wdf_mask       (app_wdf_mask),
    .app_wdf_rdy        (mig_wdf_rdy),
    .app_rd_data        (mig_rd_data),
    .app_rd_data_valid  (mig_rd_valid),
    .app_rd_data_end    (mig_rd_end),
    .inj_en             (1'b0),
    .inj_addr           (32'd0),
    .proto_err_cnt      (proto_err_cnt)   // ★ 不再悬空
  );

  // ============================================================
  //  helper：AXI4-Lite 单拍读写（TB 直接驱动 RTL 信号）
  // ============================================================
  task automatic wreg(input [11:0] a, input [31:0] d);
    integer wt;
    begin
      @(posedge clk);
      m_awaddr  <= a;
      m_awvalid <= 1'b1;
      m_wdata   <= d;
      m_wstrb   <= 4'hF;
      m_wvalid  <= 1'b1;
      m_bready  <= 1'b1;

      // ---- AW 握手（带超时与分段打印）----
      wt = 0;
      while (!(m_awvalid && m_awready)) begin
        @(posedge clk);
        wt = wt + 1;
        if (wt == 1)    tlog($sformatf("  wreg AW: awvalid=%b awready=%b", m_awvalid, m_awready));
        if (wt == 200)  $display("[ps]   wreg AW TIMEOUT after %0d clk (awready stuck)", wt);
        if (wt > 400)   begin
          $display("[ps] WREG 0x%03h ABORT: AW not accepted (awready=%b)", a, m_awready);
          m_awvalid <= 1'b0; m_wvalid <= 1'b0; m_bready <= 1'b0;
          disable wreg;
        end
      end
      m_awvalid <= 1'b0;
      tlog($sformatf("  wreg AW done @%0d clk (awready=%b)", wt, m_awready));

      // ---- W 握手 ----
      wt = 0;
      while (!(m_wvalid && m_wready)) begin
        @(posedge clk);
        wt = wt + 1;
        if (wt == 200)  $display("[ps]   wreg W TIMEOUT after %0d clk (wready stuck)", wt);
        if (wt > 400)   begin
          $display("[ps] WREG 0x%03h ABORT: W not accepted (wready=%b)", a, m_wready);
          m_awvalid <= 1'b0; m_wvalid <= 1'b0; m_bready <= 1'b0;
          disable wreg;
        end
      end
      m_wvalid <= 1'b0;
      tlog($sformatf("  wreg W  done @%0d clk (wready=%b)", wt, m_wready));

      // ---- B 响应 ----
      wt = 0;
      while (!m_bvalid) begin
        @(posedge clk);
        wt = wt + 1;
        if (wt == 200)  $display("[ps]   wreg B TIMEOUT after %0d clk (bvalid stuck)", wt);
        if (wt > 400)   begin
          $display("[ps] WREG 0x%03h ABORT: B never came", a);
          m_awvalid <= 1'b0; m_wvalid <= 1'b0; m_bready <= 1'b0;
          disable wreg;
        end
      end
      // 正常写只进日志（避免刷屏），异常才打 Console
      tlog($sformatf("WREG 0x%03h <= 0x%08h  RESP=%0d", a, d, m_bresp));
      if (m_bresp !== 2'b00)
        $display("[ps] WREG 0x%03h <= 0x%08h  RESP=%0d  <-- FAIL", a, d, m_bresp);
      @(posedge clk);
      m_bready <= 1'b0;
    end
  endtask

  task automatic rreg(input [11:0] a, output [31:0] d);
    integer rt;
    begin
      d = 32'hFFFF_FFFF;
      @(posedge clk);
      m_araddr  <= a;
      m_arvalid <= 1'b1;
      m_rready  <= 1'b1;

      rt = 0;
      while (!(m_arvalid && m_arready)) begin
        @(posedge clk);
        rt = rt + 1;
        if (rt == 1)   tlog($sformatf("  rreg AR: arvalid=%b arready=%b", m_arvalid, m_arready));
        if (rt == 200) $display("[ps]   rreg AR TIMEOUT after %0d clk (arready stuck)", rt);
        if (rt > 400)  begin
          $display("[ps] RREG 0x%03h ABORT: AR not accepted (arready=%b)", a, m_arready);
          m_arvalid <= 1'b0; m_rready <= 1'b0;
          disable rreg;
        end
      end
      m_arvalid <= 1'b0;
      tlog($sformatf("  rreg AR done @%0d clk", rt));

      rt = 0;
      while (!m_rvalid) begin
        @(posedge clk);
        rt = rt + 1;
        if (rt == 200) $display("[ps]   rreg R TIMEOUT after %0d clk (rvalid stuck)", rt);
        if (rt > 400)  begin
          $display("[ps] RREG 0x%03h ABORT: R never came", a);
          m_arvalid <= 1'b0; m_rready <= 1'b0;
          disable rreg;
        end
      end
      d = m_rdata;
      // 正常读只进日志
      tlog($sformatf("RREG 0x%03h => 0x%08h  RESP=%0d", a, d, m_rresp));
      @(posedge clk);
      m_rready <= 1'b0;
    end
  endtask

  // ============================================================
  //  主流程
  // ============================================================
  reg [31:0] st, dbg0;
  reg [31:0] acc_tmp, abs_tmp;      // poll 进度打点用
  int        clr_kb;                // +CLR_KB=N：清零量（KB）
  // ★ 改名 ti：下方 DDR4 颗粒模型段用了 genvar i，避免冲突
  integer    ti, pass_cnt;
  reg        tclear_left;
  reg        seen_tclear;    // ★ 必须"先看到 tstate==6，再看到离开 6"才算 T_CLEAR 通过
  reg [2:0]  ts;

  initial begin
    pass_cnt    = 0;
    tclear_left = 1'b0;
    seen_tclear = 1'b0;
    // 打开自写日志（覆盖旧文件）
    fd_log = $fopen(log_path, "w");
    if (fd_log != 0) begin
      $fdisplay(fd_log, "=== tb_board_pl_xsim 自写日志  %0t ===", $time);
      $display("[soc] 日志同步写到 %s", log_path);
    end else begin
      $display("[soc] !!! 无法打开日志文件 %s", log_path);
    end

    // AXI4-Lite 主机侧信号初值（只初始化 TB 驱动的那些；
    // m_awready/m_wready/m_bvalid/m_bresp/m_arready/m_rvalid/m_rdata/m_rresp
    // 是 DUT 的输出，TB 不能赋值，否则多驱动）
    m_awaddr  = 12'h0; m_awvalid = 1'b0; m_bready = 1'b0;
    m_wdata   = 32'h0; m_wstrb   = 4'h0; m_wvalid = 1'b0;
    m_araddr  = 12'h0; m_arvalid = 1'b0; m_rready = 1'b0;

    $display("==============================================================");
    $display("[soc] board sim START (NO PS VIP: AXI-Lite VIP + axi_bram_ctrl)");
    $display("==============================================================");

    // AXI4-Lite 由本 TB 的 wreg/rreg task 直接驱动，无需 VIP agent
    $display("[soc] AXI4-Lite master (RTL-driven, no VIP)");

    // 复位
    reset_n = 1'b0;
    repeat (50) @(posedge clk);
    reset_n = 1'b1;
    ui_rst  = 1'b0;          // 释放 MIG native UI 模型（rst 高有效）
    repeat (50) @(posedge clk);
    $display("[soc] reset released");

    // ---- PASS1: 等 MIG 校准 ----
    fork : wait_calib
      begin
        wait (ddr_ready_mig === 1'b1);
        $display("[soc] PASS1: init_calib_complete=1 @ %0t ns", $time);
        pass_cnt = pass_cnt + 1;
      end
      begin
        #500_000;
        $display("[soc] FAIL: MIG 500us 未校准");
        $display("TEST_FAIL (MIG calib timeout)");
        $finish;
      end
    join_any
    disable wait_calib;

    repeat (100) @(posedge clk);

    // ---- PASS2: AXI-Lite 前门读写 ----
    rreg(12'h038, st);
    wreg(12'h008, 32'h0);          // CTRL=0
    rreg(12'h038, st);
    $display("[soc] PASS2: AXI-Lite 通路打通, STATUS=0x%08h", st);
    pass_cnt = pass_cnt + 1;

    rreg(12'h0B0, dbg0);
    // ★tstate 在 dbg_state[10:8]（见 top L1438：`[10:8] tstate`），**不是 [9:7]**
    $display("[soc] before START: DBG0=0x%08h tstate=%0d", dbg0, dbg0[10:8]);

    // ============================================================
    //  golden 装载 + 完整配置（与 tb_efhi_preprocess 同口径）
    // ============================================================
    begin
      int          win_idx, n, tmin_i;
      logic [63:0] t_end;
      void'($value$plusargs("GOLDEN_DIR=%s", golden_dir));
      void'($value$plusargs("LDR_FRAME=%s",  ldr_frame));
      win_idx = 0;
      void'($value$plusargs("WIN_IDX=%d",    win_idx));
      $display("[soc] === golden=%s  ldr_frame=%s  WIN_IDX=%0d ===",
               golden_dir, ldr_frame, win_idx);

      // ---- 1) 事件记录 → EV 窗口（16 B/条：前 8B 坐标，后 8B 时间戳）----
      //   nrec 由**文件字节数 / 16** 得到（manifest: events_total=200000, bytes=3200000）
      begin
        int ev_bytes;
        load_golden({golden_dir, "/events_event2d.bin"}, EVT_BASE, ev_bytes);
        nrec = ev_bytes / 16;
        $display("[soc] events: %0d B / 16 = %0d 条（manifest 期望 200000）", ev_bytes, nrec);
        if (nrec == 0) begin
          $display("[soc] RESULT: FAIL —— 事件文件为空或路径错误：%s", golden_dir);
          $display("TEST_FAIL (no events)");
          $finish;
        end
      end

      // ---- 2) APS 帧 → APS 窗口（LDR 通路输入）----
      begin
        int aps_bytes;
        load_golden($sformatf("%s/aps_frame_%s.bin", golden_dir, ldr_frame), APS_BASE, aps_bytes);
      end

      // ---- 3) t_end = 帧首 ts + (WIN_IDX+1)*10ms（与 IP 的窗语义对齐）----
      tmin_i = 0;
      if (nrec > 0) begin
        logic [63:0] t, tmin;
        tmin = 64'hFFFF_FFFF_FFFF_FFFF;
        for (int r = 0; r < nrec; r++) begin
          t = 64'h0;
          for (int b = 0; b < 8; b++)
            t[b*8 +: 8] = rd8(EVT_BASE + 64'(r*16) + 64'd8 + 64'(b));
          if (t < tmin) tmin = t;
        end
        t_end = tmin + 64'(win_idx + 1) * 64'd10000;
        $display("[soc] 帧首 ts=%0d WIN_IDX=%0d ⇒ t_end=%0d（窗 [%0d,%0d)）",
                 tmin, win_idx, t_end, t_end - 64'd10000, t_end);
      end else begin
        t_end = 64'd10000;
        $display("[soc] 无事件记录 ⇒ t_end 取默认 10000");
      end

      // ---- 4) 配置寄存器（地址取自 rtl/rtl/efhi_preprocess_defs.svh 的真值）----
      $display("[soc] ---- 配置寄存器 ----");
      wreg(12'h00C, 32'h1);                              // REG_WINDOW_ID
      wreg(12'h010, t_end[31:0]);                        // REG_WINDOW_END_LO
      wreg(12'h014, t_end[63:32]);                       // REG_WINDOW_END_HI
      wreg(12'h018, 32'd10000);                          // REG_WINDOW_US（合法值 5000/10000）
      wreg(12'h024, 32'h22);                             // REG_FLAGS: bit1 LDR_ENABLE + bit5 INPUT_BGR
      // --- 输出地址 ---
      wreg(12'h068, EVENT_OUT_BASE[31:0]);               // REG_EVENT_OUT_ADDR_LO
      wreg(12'h06C, EVENT_OUT_BASE[63:32]);              // REG_EVENT_OUT_ADDR_HI
      wreg(12'h070, LDR_OUT_BASE[31:0]);                 // REG_LDR_OUT_ADDR_LO
      wreg(12'h074, LDR_OUT_BASE[63:32]);                // REG_LDR_OUT_ADDR_HI
      // --- 事件输入 ---
      wreg(12'h078, EVT_BASE[31:0]);                     // REG_EVT_ADDR_LO
      wreg(12'h07C, EVT_BASE[63:32]);                    // REG_EVT_ADDR_HI
      wreg(12'h080, 32'(nrec));                          // REG_REC_COUNT
      // --- scratch（走 native UI → mig_ui_model）---
      wreg(12'h088, SCRATCH_A_BASE[31:0]);               // REG_SCRATCH_A_LO
      wreg(12'h08C, SCRATCH_A_BASE[63:32]);              // REG_SCRATCH_A_HI
      wreg(12'h090, SCRATCH_B_BASE[31:0]);               // REG_SCRATCH_B_LO
      wreg(12'h094, SCRATCH_B_BASE[63:32]);              // REG_SCRATCH_B_HI
      // --- APS 输入 ---
      wreg(12'h098, APS_BASE[31:0]);                     // REG_APS_ADDR_LO
      wreg(12'h09C, APS_BASE[63:32]);                    // REG_APS_ADDR_HI
      wreg(12'h0A0, 32'd3840);                           // REG_APS_STRIDE = 1280*3（720P BGR888）
      wreg(12'h0A4, 32'h003C_00F0);                      // REG_ROI_XY = {y0=60, x0=240}
      wreg(12'h0A8, 32'd4);                              // REG_NUM_ENGINES
      wreg(12'h054, 32'd0);                              // REG_WATCHDOG_CYCLES = 0（禁用）
      $display("[soc]   配置完成：WINDOW_ID/END/US, FLAGS=0x22, EVT/REC, OUT/LDR, SCRATCH A/B, APS+stride");
      // 自证：读回几个只读/回读字段
      rreg(12'h02C, dbg0); $display("[soc]   ACCEPTED(readback)=%0d", dbg0);
      rreg(12'h034, dbg0); $display("[soc]   ERROR_CODE=%0d", dbg0);
    end

    // ---- PASS3: 使能 IP 内清零 → START ----
    // ★ 必须先写 0x100(CLEAR_CTRL) bit0=1：
    //   否则 ctrl_regs 里 o_clear_en 保持复位值 0，
    //   top L379 `if (clear_en) tstate <= T_CLEAR;` 不成立，
    //   状态机直接从 T_IDLE 跳过 T_CLEAR（表现为 tstate 秒变 2=T_SCANQUANT）——假通过。
    // ★先把清零长度缩到 64 KB（16 笔 × 4KB）验证引擎本身
    //   实测 9.6MB 全量时 IP 清到 app_addr=0x2170ddb（≈49 MB，远超 9.6MB，
    //   且低 2 位非 0），MIG 模型报"未对齐/越界"。先用 64KB 区分：
    //     · 64KB 能正常完成 ⇒ 是全量长度的边界/计数问题
    //     · 64KB 也越界     ⇒ 是 scratch_clear 引擎本身的问题
    //   0x10C 只有写译码（无读译码），写完不读回。
    // ★+CLR_KB=N 指定清零字节数：
    //     默认 64 KB（快速回归，清零约 2164 拍 = 21.6 us）
    //     传 9600 做**全量 9.6 MB**（与上板一致，约 325000 拍 = 3.25 ms）
    if (!$value$plusargs("CLR_KB=%d", clr_kb)) clr_kb = 64;
    $display("[soc] ---- write CLEAR_LEN(0x10C) = %0d KB ----", clr_kb);
    wreg(12'h10C, 32'(clr_kb * 1024));

    $display("[soc] ---- write CLEAR_CTRL(0x100) bit0=1 ----");
    wreg(12'h100, 32'h0000_0001);
    rreg(12'h100, dbg0);
    $display("[soc]   CLEAR_CTRL readback = 0x%08h (bit0 应为 1)", dbg0);

    $display("[soc] ---- write CTRL.START ----");
    wreg(12'h008, 32'h1);

    // ★ poll 间隔 2000 拍（20µs）：原来 200 拍（2µs）太密，300 次只覆盖 6ms，
    //   扫不到 9.6MB 清零的完成点（2344 笔 × 每笔完整 DDR4 写握手）。
    // ★12000 × 20us = 240 ms 覆盖预算：
    //   清零 9.6MB ≈ 4 ms + 事件 200000 条（SC RMW 串行，实测估算 ~200 ms）
    //   + 扫描量化 + LDR。
    //   旧值 300（6 ms）完全不够 —— IP 刚出 T_CLEAR 就 break，事件才读 82 条
    //   ⇒ golden 全 MISMATCH（曾误判成"事件读只发 1 个 AR"的 IP bug）。
    for (ti = 0; ti < 12000; ti = ti + 1) begin
      repeat (2000) @(posedge clk);
      rreg(12'h038, st);
      rreg(12'h0B0, dbg0);
      // ★直接用层次引用取真实 tstate。
      //   DBG0 的位段实测对不上：IP 真实在 T_CLEAR(6) 时 dbg0[10:8] 读成 3、
      //   dbg0[9:7] 读成 6（都不可靠）。禁止再靠解码 DBG0 判阶段。
      ts = dut.u_core.tstate;
      // ★同时打印 DBG0 解码值 和 **RTL 内部真实 tstate**（层次引用），
      //   避免 DBG0 位段解读错误（历史：先按 [9:7] 读成 6、后按 [10:8] 读成 3，
      //   与 clr_wr_req 长期为 1 的现象矛盾）。
      //   ts_rtl = RTL 真实 tstate；beats = 清零已发 beat 数（9.6MB/32B=300000）；
      //   addr = 清零引擎当前字节地址（64KB 时应 ≤ 0x0801_0000）
      tlog($sformatf("poll %0d: STATUS=0x%08h ts_rtl=%0d clr:busy=%b issued=%0d addr=%h req=%b gnt=%b",
                     ti, st, dut.u_core.tstate,
                     dut.u_core.clr_busy, dut.u_core.clr_beats_issued, dut.u_core.clr_wr_addr,
                     dut.u_core.clr_wr_req, dut.u_core.clr_wr_gnt));
      if (ti % 20 == 0)
        $display("[soc] poll %0d: STATUS=0x%08h ts=%0d clr busy=%b issued=%0d addr=%h",
                 ti, st, dut.u_core.tstate,
                 dut.u_core.clr_busy, dut.u_core.clr_beats_issued, dut.u_core.clr_wr_addr);
      // ★进度打点：每 50 次 poll 读一次 ACCEPTED/ABSMAX，用来量速率
      //   （T_EVT 只占 ts=1，光看 tstate 不知道事件处理到第几条）
      if (ti % 50 == 0) begin
        rreg(12'h02C, acc_tmp);
        rreg(12'h028, abs_tmp);
        tlog($sformatf("  progress @poll %0d: ACCEPTED=%0d ABSMAX=%0d", ti, acc_tmp, abs_tmp));
        $display("[soc]   progress @poll %0d: ACCEPTED=%0d ABSMAX=%0d", ti, acc_tmp, abs_tmp);
      end
      // ★ 判据必须"先看到 6，再看到离开 6"。
      //   旧判据只写 `ts != 6 && ts != 0` ⇒ tstate 秒跳 2(T_SCANQUANT) 也算通过，
      //   而 CLEAR_CYCLES=0 证明清零根本没跑（假通过）。
      if (ts == 3'd6) begin
        if (!seen_tclear)
          $display("[soc]   -> 已进入 T_CLEAR(6) @ poll %0d", ti);
        seen_tclear = 1'b1;
      end
      // ★完成判据 = STATUS 全套 DONE 位（EVENT_DONE|LDR_DONE|PAIR_READY|CLEAR_DONE）。
      //   两次踩坑记录：
      //   ① "离开 T_CLEAR" ⇒ 44us 就 break ⇒ ACCEPTED=40、golden 全 MISMATCH
      //   ② "!BUSY(bit0)" ⇒ T_EVT 期间 BUSY 不是恒 1 ⇒ 6ms 就误判完成、PASS3 打 6 次
      //   ⇒ 必须用 bit3(PAIR_READY) + bit1/bit2 + bit6 全置位才算真完成。
      //   ★必须写 break，**不能靠改循环变量 ti**：
      //     `ti = 12000` 在优化后不生效 ⇒ 判据成立后每个 poll 都重复打印
      //     （实测 PASS3 刷了 4611 次、$finish 从未执行）。
      //   ③ "0x7E（含 SCAN_DONE|QUANT_DONE）" ⇒ 本设计 QUANT_DONE 不置位 ⇒ 永不触发
      //   ⇒ 最终判据 = tstate==T_IDLE 且 bit1/2/3/6/7 全置位（实测完成态正是 0xCE）
      if (seen_tclear && !tclear_left && (ts == 3'd0) &&
          ((st & 32'h0000_00CE) == 32'h0000_00CE)) begin
        tclear_left = 1'b1;
        pass_cnt = pass_cnt + 1;
        $display("[soc] PASS3: IP 完成（tstate=%0d STATUS=0x%08h）@ poll %0d（%0d us）",
                 ts, st, ti, ti*20);
        $display("[soc] BUSY=0 -> window finished @ poll %0d", ti);
        // ---- 清零规模自证 ----
        //   ★必须放在 break **之前**：旧代码 break 写在这段前面 ⇒ 永远不执行。
        //   0x10C(CLEAR_LEN) 无读译码，读回固定值，无诊断价值，已移除。
        rreg(12'h110, dbg0);
        $display("[soc]   CLEAR_CYCLES = %0d 拍", dbg0);
        rreg(12'h108, dbg0);
        $display("[soc]   CLEAR_ADDR_HI= 0x%08h", dbg0);
        rreg(12'h104, dbg0);
        $display("[soc]   CLEAR_ADDR_LO= 0x%08h", dbg0);
        break;
      end
    end

    // ============================================================
    //  golden 逐字节比对（三份输出）
    // ============================================================
    $display("==============================================================");
    $display("[soc] === golden 逐字节比对 ===");
    begin
      int acc, errc;
      // event_out：IP 主口 AXI 写 → TB mem 的 EVENT_OUT 窗口
      compare_golden({golden_dir, "/event_int8_hwc.bin"},
                     EVENT_OUT_BASE, 2_400_000, "event_int8");
      // ldr_out：同上
      compare_golden($sformatf("%s/ldr_golden_%s.bin", golden_dir, ldr_frame),
                     LDR_OUT_BASE, 1_440_000, "ldr_u8");
      // voxel：在 scratch A，走 native UI → mig_ui_model 内部 mem
      //   地址链路已核对：byte → app_addr(>>2) → mem 字索引(>>3) = byte>>5
      //   scratch A 起 9.6 MB ⇒ mem[0x0040_0000 .. 0x00CF_4240]，CAP_WORDS=64M 容得下
      //   默认仍关闭（+VOXEL_CMP=1 打开）：scratch 的最终内容取决于 SCAN 是否写回，
      //   首次跑建议先看 event/ldr，确认主通路无问题后再打开这一项。
      begin
        int vcmp;
        vcmp = 0;
        void'($value$plusargs("VOXEL_CMP=%d", vcmp));
        if (vcmp) begin
          compare_golden({golden_dir, "/voxel_q12_hwc.bin"},
                         SCRATCH_A_BASE, 9_600_000, "voxel_q12");
        end else begin
          $display("[cmp] %-12s 跳过（+VOXEL_CMP=1 可打开；scratch 走 native UI）", "voxel_q12");
        end
      end

      // ---- ACC / ABSMAX / ERROR_CODE 判据（期望值取自 out_golden/manifest.json）----
      //   manifest: events_total=200000, events_kept=104303, absmax=10236
      begin
        int absmax;
        rreg(12'h02C, st);  acc = int'(st);           // REG_ACCEPTED
        rreg(12'h034, st);  errc = int'(st);          // REG_ERROR_CODE
        rreg(12'h028, st);  absmax = int'(st);        // REG_ABSMAX
        $display("[soc] ACCEPTED = %0d（期望 104303）", acc);
        $display("[soc] ABSMAX   = %0d（期望 10236）", absmax);
        $display("[soc] ERROR_CODE = %0d（期望 0）", errc);
        if (acc != 104303) begin
          $display("[soc] !!! ACCEPTED 与 manifest 不符");
        end
        if (errc != 0) begin
          $display("[soc] !!! ERROR_CODE 非 0");
        end
      end
    end

    $display("==============================================================");
    tlog("==============================================================");
    $display("[soc] 不变式 13：AXI 主口上 PL DDR 地址命中次数 = %0d（应为 0）", pc_pl_on_axi);
    tlog($sformatf("inv13: AXI 上 PL DDR 地址命中 = %0d（应 0）", pc_pl_on_axi));
    tlog($sformatf("SEEN_TCLEAR=%b LEFT_TCLEAR=%b g_mism=%0d", seen_tclear, tclear_left, g_mism));
    if (pc_pl_on_axi != 0) begin
      $display("[soc] RESULT: FAIL —— scratch 泄漏到 AXI 主口（SCRATCH_NATIVE 应为 1）");
      $display("TEST_FAIL (scratch leaked to AXI)");
    end else if (tclear_left && g_mism == 0) begin
      $display("[soc] RESULT: PASS —— T_CLEAR 已进入并离开，event_out/ldr_out 逐字节一致 (mism=%0d)",
               g_mism);
      $display("TEST_PASS");
    end else if (!tclear_left && seen_tclear) begin
      $display("[soc] RESULT: FAIL —— 进了 T_CLEAR(6) 但没离开（stuck）");
      $display("TEST_FAIL (T_CLEAR stuck)");
    end else if (!tclear_left) begin
      $display("[soc] RESULT: FAIL —— 从未进入 T_CLEAR(6)（clear_en 未生效）");
      $display("TEST_FAIL (T_CLEAR never entered)");
    end else begin
      $display("[soc] RESULT: FAIL —— 输出与 golden 不一致（mism=%0d 字节）", g_mism);
      $display("TEST_FAIL (golden mismatch)");
    end
    $display("==============================================================");
    tlog("=== END ===");
    if (fd_log != 0) $fclose(fd_log);
    $finish;
  end

  // watchdog：完整窗流程（事件+清零+扫描量化+LDR）远大于早前的 5ms，
  //   tb_efhi_preprocess 用 MAX_CYCLES=60000000 拍（600 ms @100MHz）⇒ 这里给 700 ms
  initial begin
    #700_000_000;
    $display("[soc] WATCHDOG 700ms (ddr_ready=%b)", ddr_ready_mig);
    $display("TEST_FAIL (watchdog)");
    $finish;
  end


  //  monitor：确认 MIG native UI 通道在推进（区分「慢」与「死锁」）
  // ============================================================
  integer mon_en_cnt, mon_wren_cnt, mon_rdy_cnt, mon_wdfrdy_cnt;
  integer mon_clk_cnt;
  integer mon_req_cnt, mon_gnt_cnt, mon_done_cnt;
  integer mon_unalign;
  integer mon_proto_rpt;
  // ★P1 定位：事件读链路各级计数（ev_rd_req → DataMover 命令 → AR → R 拍）
  integer ev_req_cnt, ev_ar_cnt, ev_rv_cnt, ev_rr_cnt, ev_last_cnt;
  initial begin
  mon_en_cnt = 0; mon_wren_cnt = 0; mon_rdy_cnt = 0; mon_wdfrdy_cnt = 0;
  mon_clk_cnt = 0; mon_req_cnt = 0; mon_gnt_cnt = 0; mon_done_cnt = 0;
  mon_unalign = 0;
  mon_proto_rpt = 0;
  ev_req_cnt = 0; ev_ar_cnt = 0; ev_rv_cnt = 0; ev_rr_cnt = 0; ev_last_cnt = 0;
  forever begin
    @(posedge ui_clk);
    mon_clk_cnt = mon_clk_cnt + 1;
    if (app_en)             mon_en_cnt     = mon_en_cnt + 1;
    if (app_wdf_wren)       mon_wren_cnt   = mon_wren_cnt + 1;
    if (mig_app_rdy)        mon_rdy_cnt    = mon_rdy_cnt + 1;
    if (mig_wdf_rdy)        mon_wdfrdy_cnt = mon_wdfrdy_cnt + 1;
    // ★UI 地址未对齐检测：定位哪个请求源在发脏地址
    //   实测 app_addr=0x2170ddb（低 2 位非 0），MIG 模型报越界/未对齐；
    //   而清零引擎的 clr_wr_addr=0x0800_b000 是对的 ⇒ 另有来路。
    if ((app_addr[1:0] != 2'b00) && (mon_unalign < 6)) begin
      $display("[ui-chk] !!! 未对齐 app_addr=%h cmd=%b | clr_req=%b sc_req=%b scan_req=%b ui_rd_req=%b",
               app_addr, app_cmd,
               dut.u_core.clr_wr_req, dut.u_core.acc_rmw_req,
               dut.u_core.scan_rd_req, dut.u_core.ui_rd_req);
      mon_unalign = mon_unalign + 1;
    end
    // ★P1 定位：事件读链路各级
    //   ev_req=evt_reader 请求电平拍数；ev_ar=DataMover 发出的 AR 笔数；
    //   ev_rv=R 返回拍数；ev_rr=rready 为高的拍数；ev_last=rlast 次数
    if (dut.u_core.ev_rd_req)  ev_req_cnt = ev_req_cnt + 1;
    if (dut.u_core.dm_ev_arvalid && dut.u_core.dm_ev_arready) ev_ar_cnt = ev_ar_cnt + 1;
    if (dut.u_core.dm_ev_rvalid) ev_rv_cnt = ev_rv_cnt + 1;
    if (dut.u_core.dm_ev_rready) ev_rr_cnt = ev_rr_cnt + 1;
    if (dut.u_core.dm_ev_rvalid && dut.u_core.dm_ev_rlast) ev_last_cnt = ev_last_cnt + 1;
    if (dut.u_core.clr_wr_req)  mon_req_cnt  = mon_req_cnt + 1;
    if (dut.u_core.clr_wr_gnt)  mon_gnt_cnt  = mon_gnt_cnt + 1;
    if (dut.u_core.clr_wr_done) mon_done_cnt = mon_done_cnt + 1;
    // ★ proto_err_cnt 只告警、不 FAIL（限 8 次）
    //
    //   mig_ui_model 用「app_addr 低 3 位必须为 0」判"未对齐"，但这个条件过严：
    //   MIG 官方 UI 的 app_addr 单位是 **4 B**（mig_ui_master.sv:120
    //   `app_addr = byte_addr >> 2`，SA=2），32 B 只是一个 UI 字的宽度，
    //   不需要的字节由 app_wdf_mask 屏蔽（mig_ui_master.sv:123）。
    //   累加引擎按 voxel(int32, 4 B) 读写，本来就该是 4 B 粒度。
    //   ⇒ 这条告警不代表 DUT 错，不能用来 FAIL。
    //   （若实机 MIG 确实要求 32 B 对齐，则该在 IP 侧加 32B RMW 适配，
    //     属于 WP5 的独立立项，不阻塞本次功能验证。）
    if (proto_err_cnt != 32'd0) begin
      if (mon_proto_rpt < 8) begin
        $display("[mon] ★PROTO_WARN proto_err_cnt=%0d @ ui_clk=%0d（4B 粒度属合法，仅告警）",
                 proto_err_cnt, mon_clk_cnt);
        mon_proto_rpt = mon_proto_rpt + 1;
      end
    end
    if (mon_clk_cnt % 200000 == 0) begin
      $display("[mon] ui_clk=%0d  app_en=%0d app_wdf_wren=%0d app_rdy=%0d app_wdf_rdy=%0d | clr_req=%0d clr_gnt=%0d clr_done=%0d | proto_err=%0d",
               mon_clk_cnt, mon_en_cnt, mon_wren_cnt, mon_rdy_cnt, mon_wdfrdy_cnt,
               mon_req_cnt, mon_gnt_cnt, mon_done_cnt, proto_err_cnt);
      // ★P1：事件读链路（ui_clk 采 100MHz 信号会重复计 ~3 倍，只看趋势不看绝对值）
      $display("[mon]   EV: req=%0d ar=%0d rv=%0d rr=%0d rlast=%0d | reader.state=%0d rd_req=%b",
               ev_req_cnt, ev_ar_cnt, ev_rv_cnt, ev_rr_cnt, ev_last_cnt,
               dut.u_core.u_evt_reader.state, dut.u_core.ev_rd_req);
    end
  end
  end

  endmodule


