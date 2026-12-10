// ============================================================================
// axi_datamover_mm2s.v -- Xilinx axi_datamover(5.1, MM2S-only) 的简化外壳
//
//   * 为什么需要它：真 IP 的端口是 s_axis_mm2s_cmd_tdata / m_axi_mm2s_araddr
//     这种长名，而 efhi_preprocess_top 里例化用的是简化名（cmd_tdata/araddr）。
//     没有这层外壳，综合期 module 'axi_datamover' 无法解析。
//   * 只在综合路径生效：仿真用 axi_datamover_model（rtl/rtl/axi_datamover_model.sv），
//     两者端口完全一致，因此 top 里 ifdef 切换时无需改连线。
//   * 内部例化的核心名由 package_ip.tcl 的 create_ip -module_name 决定，
//     固定为 axi_datamover_core。
// ============================================================================
`ifndef NATIVE_SIM
`define DM_WRAP_ON
`endif
`ifdef USE_REAL_DM
`define DM_WRAP_ON
`endif
`ifdef DM_WRAP_ON

module axi_datamover_mm2s #(
  parameter integer DATA_W    = 256,
  parameter integer ADDR_W    = 32,
  parameter integer BTT_W     = 16,
  parameter integer MAX_BURST = 64
) (
  input  wire                        clk,
  input  wire                        rstn,
  // 命令 AXIS（72 bit）
  input  wire [71:0]                 cmd_tdata,
  input  wire                        cmd_tvalid,
  output wire                        cmd_tready,
  // 数据 AXIS
  output wire [DATA_W-1:0]           m_tdata,
  output wire [DATA_W/8-1:0]         m_tkeep,
  output wire                        m_tlast,
  output wire                        m_tvalid,
  input  wire                        m_tready,
  // 状态 AXIS
  output wire [7:0]                  sts_tdata,
  output wire                        sts_tvalid,
  input  wire                        sts_tready,
  // AXI4 读主口
  output wire [31:0]                 araddr,
  output wire [7:0]                  arlen,
  output wire [2:0]                  arsize,
  output wire [1:0]                  arburst,
  output wire                        arvalid,
  input  wire                        arready,
  input  wire [DATA_W-1:0]           rdata,
  input  wire [1:0]                  rresp,
  input  wire                        rlast,
  input  wire                        rvalid,
  output wire                        rready
);

  wire [3:0]  core_arid;
  wire [2:0]  core_arprot;
  wire [3:0]  core_arcache;
  wire [3:0]  core_aruser;
  wire [0:0]  core_sts_tkeep;
  wire        core_sts_tlast;
  wire        core_err;

  axi_datamover_core u_core (
    .m_axi_mm2s_aclk            (clk),
    .m_axi_mm2s_aresetn         (rstn),
    .mm2s_err                   (core_err),
    .m_axis_mm2s_cmdsts_aclk    (clk),
    .m_axis_mm2s_cmdsts_aresetn (rstn),
    .s_axis_mm2s_cmd_tvalid     (cmd_tvalid),
    .s_axis_mm2s_cmd_tready     (cmd_tready),
    .s_axis_mm2s_cmd_tdata      (cmd_tdata),
    .m_axis_mm2s_sts_tvalid     (sts_tvalid),
    .m_axis_mm2s_sts_tready     (sts_tready),
    .m_axis_mm2s_sts_tdata      (sts_tdata),
    .m_axis_mm2s_sts_tkeep      (core_sts_tkeep),
    .m_axis_mm2s_sts_tlast      (core_sts_tlast),
    .m_axi_mm2s_arid            (core_arid),
    .m_axi_mm2s_araddr          (araddr),
    .m_axi_mm2s_arlen           (arlen),
    .m_axi_mm2s_arsize          (arsize),
    .m_axi_mm2s_arburst         (arburst),
    .m_axi_mm2s_arprot          (core_arprot),
    .m_axi_mm2s_arcache         (core_arcache),
    .m_axi_mm2s_aruser          (core_aruser),
    .m_axi_mm2s_arvalid         (arvalid),
    .m_axi_mm2s_arready         (arready),
    .m_axi_mm2s_rdata           (rdata),
    .m_axi_mm2s_rresp           (rresp),
    .m_axi_mm2s_rlast           (rlast),
    .m_axi_mm2s_rvalid          (rvalid),
    .m_axi_mm2s_rready          (rready),
    .m_axis_mm2s_tdata          (m_tdata),
    .m_axis_mm2s_tkeep          (m_tkeep),
    .m_axis_mm2s_tlast          (m_tlast),
    .m_axis_mm2s_tvalid         (m_tvalid),
    .m_axis_mm2s_tready         (m_tready)
  );

endmodule

`endif