// ============================================================================
// tb_efhi_vipslv —— xsim 主线：DUT + Xilinx SLAVE VIP（带 memory model）协议验证
//
//   拓扑（官方推荐形态，无 passthrough）：
//       DUT.M_AXI  ──►  axi_vip_mem（INTERFACE_MODE=SLAVE, mem_model）
//                        · start_slave() 自动产生 slave 时序（回 B / 回 R 数据）
//                        · 内置协议检查器（axi_vip_axi4pc）
//
//   定位：**只做协议验证**（不做 golden 逐字节比对 —— 那由 tb_efhi_preprocess 在
//         xsim/ModelSim 上完成）。因此内存内容全 0 即可，无需 backdoor 预填。
//
//   判据：DUT 跑完一窗（done irq）+ VIP 日志无 AXI4_* 协议错误
// ============================================================================
`timescale 1ns/1ps
`include "efhi_preprocess_defs.svh"
import axi_vip_pkg::*;
import axi_vip_mem_pkg::*;

module tb_efhi_vipslv;

  localparam int AW = 64, DW = 256, IW = 4;

  logic clk = 1'b0, reset_n = 1'b0;
  always #5 clk = ~clk;                        // 100 MHz
  initial begin
    reset_n = 1'b0;
    repeat (20) @(posedge clk);
    reset_n = 1'b1;
  end

  // ---------------------------------------------------------------- AXI4-Lite（TB 驱动）
  logic [11:0] s_awaddr  = '0;
  logic        s_awvalid = 1'b0, s_awready;
  logic [31:0] s_wdata   = '0;
  logic [3:0]  s_wstrb   = '1;
  logic        s_wvalid  = 1'b0, s_wready;
  logic [1:0]  s_bresp;
  logic        s_bvalid, s_bready = 1'b1;
  logic [11:0] s_araddr  = '0;
  logic        s_arvalid = 1'b0, s_arready;
  logic [31:0] s_rdata;
  logic [1:0]  s_rresp;
  logic        s_rvalid, s_rready = 1'b1;

  // ---------------------------------------------------------------- M_AXI（接 SLAVE VIP）
  logic [IW-1:0] m_awid;   logic [AW-1:0] m_awaddr; logic [7:0] m_awlen;  logic [2:0] m_awsize;
  logic [1:0]    m_awburst; logic m_awvalid, m_awready;
  logic [DW-1:0] m_wdata;  logic [DW/8-1:0] m_wstrb; logic m_wlast, m_wvalid, m_wready;
  logic [IW-1:0] m_bid;    logic [1:0] m_bresp;     logic m_bvalid, m_bready;
  logic [IW-1:0] m_arid;   logic [AW-1:0] m_araddr; logic [7:0] m_arlen;  logic [2:0] m_arsize;
  logic [1:0]    m_arburst; logic m_arvalid, m_arready;
  logic [IW-1:0] m_rid;    logic [DW-1:0] m_rdata;  logic [1:0] m_rresp;  logic m_rlast, m_rvalid, m_rready;

  logic irq;

  // ---------------------------------------------------------------- DUT
  efhi_preprocess_top #(
    .NUM_ENGINES(4), .C_S_AXI_ADDR_WIDTH(12),
    .M_AXI_ADDR_WIDTH(64), .M_AXI_DATA_WIDTH(256), .M_AXI_ID_WIDTH(4)
  ) dut (
    .clk(clk), .reset_n(reset_n),
    .s_axi_awaddr(s_awaddr), .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
    .s_axi_wdata(s_wdata), .s_axi_wstrb(s_wstrb), .s_axi_wvalid(s_wvalid), .s_axi_wready(s_wready),
    .s_axi_bresp(s_bresp), .s_axi_bvalid(s_bvalid), .s_axi_bready(s_bready),
    .s_axi_araddr(s_araddr), .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
    .s_axi_rdata(s_rdata), .s_axi_rresp(s_rresp), .s_axi_rvalid(s_rvalid), .s_axi_rready(s_rready),
    .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen), .m_axi_awsize(m_awsize),
    .m_axi_awburst(m_awburst), .m_axi_awvalid(m_awvalid), .m_axi_awready(m_awready),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast), .m_axi_wvalid(m_wvalid),
    .m_axi_wready(m_wready), .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(m_bvalid),
    .m_axi_bready(m_bready),
    .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen), .m_axi_arsize(m_arsize),
    .m_axi_arburst(m_arburst), .m_axi_arvalid(m_arvalid), .m_axi_arready(m_arready),
    .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp), .m_axi_rlast(m_rlast),
    .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready),
    .irq(irq)
  );

  // ---------------------------------------------------------------- SLAVE VIP（响应端 + 协议检查）
  axi_vip_mem u_slv (
    .aclk(clk), .aresetn(reset_n),
    .s_axi_awid(m_awid), .s_axi_awaddr(m_awaddr), .s_axi_awlen(m_awlen),
    .s_axi_awsize(m_awsize), .s_axi_awburst(m_awburst), .s_axi_awlock(1'b0),
    .s_axi_awcache(4'h0), .s_axi_awprot(3'h0), .s_axi_awregion(4'h0),
    .s_axi_awqos(4'h0), .s_axi_awvalid(m_awvalid), .s_axi_awready(m_awready),
    .s_axi_wdata(m_wdata), .s_axi_wstrb(m_wstrb), .s_axi_wlast(m_wlast),
    .s_axi_wvalid(m_wvalid), .s_axi_wready(m_wready),
    .s_axi_bid(m_bid), .s_axi_bresp(m_bresp), .s_axi_bvalid(m_bvalid), .s_axi_bready(m_bready),
    .s_axi_arid(m_arid), .s_axi_araddr(m_araddr), .s_axi_arlen(m_arlen),
    .s_axi_arsize(m_arsize), .s_axi_arburst(m_arburst), .s_axi_arlock(1'b0),
    .s_axi_arcache(4'h0), .s_axi_arprot(3'h0), .s_axi_arregion(4'h0),
    .s_axi_arqos(4'h0), .s_axi_arvalid(m_arvalid), .s_axi_arready(m_arready),
    .s_axi_rid(m_rid), .s_axi_rdata(m_rdata), .s_axi_rresp(m_rresp),
    .s_axi_rlast(m_rlast), .s_axi_rvalid(m_rvalid), .s_axi_rready(m_rready)
  );

  axi_vip_mem_slv_mem_t slv_agent;
  initial begin
    slv_agent = new("slave vip agent", u_slv.inst.IF);
    slv_agent.set_agent_tag("Slave VIP");
    slv_agent.set_verbosity(0);
    slv_agent.start_slave();                 // 自动 slave 时序 + memory 响应
    $display("[vipslv] SLAVE VIP started @%0t", $time);
  end

  // ---------------------------------------------------------------- AXI4-Lite 写/读
  task automatic axi_lite_write(input [11:0] addr, input [31:0] data);
    @(posedge clk);
    s_awaddr <= addr; s_awvalid <= 1'b1; s_wdata <= data; s_wstrb <= 4'hF; s_wvalid <= 1'b1;
    fork
      begin @(posedge clk iff s_awready); s_awvalid <= 1'b0; end
      begin @(posedge clk iff s_wready);  s_wvalid <= 1'b0; end
    join
    @(posedge clk iff s_bvalid);
    @(posedge clk);
  endtask

  // ---------------------------------------------------------------- 主流程
  int max_cycles = 20000000;

  initial begin
    void'($value$plusargs("MAX_CYCLES=%d", max_cycles));
    wait (reset_n === 1'b1);
    repeat (20) @(posedge clk);

    // 最小配置（数据内容不重要：只验证协议）
    axi_lite_write(`REG_EVT_ADDR_LO,      32'h0000_0000);
    axi_lite_write(`REG_EVT_ADDR_HI,      32'd0);
    axi_lite_write(`REG_REC_COUNT,        32'd2000);
    axi_lite_write(`REG_EVENT_OUT_ADDR_LO,32'h0020_0000);
    axi_lite_write(`REG_EVENT_OUT_ADDR_HI,32'd0);
    axi_lite_write(`REG_LDR_OUT_ADDR_LO,  32'h0200_0000);
    axi_lite_write(`REG_LDR_OUT_ADDR_HI,  32'd0);
    axi_lite_write(`REG_SCRATCH_A_LO,     32'h0100_0000);
    axi_lite_write(`REG_SCRATCH_A_HI,     32'd0);
    axi_lite_write(`REG_APS_ADDR_LO,      32'h0300_0000);
    axi_lite_write(`REG_APS_ADDR_HI,      32'd0);
    axi_lite_write(`REG_APS_STRIDE,       32'd2560);
    axi_lite_write(`REG_ROI_XY,           32'h003C_00F0);      // {y0=60, x0=240}
    axi_lite_write(`REG_NUM_ENGINES,      32'd4);
    axi_lite_write(`REG_WINDOW_US,        32'd10000);
    axi_lite_write(`REG_WINDOW_END_LO,  32'd0);
    axi_lite_write(`REG_WINDOW_END_HI,  32'd0);
    axi_lite_write(`REG_WATCHDOG_CYCLES,  32'd0);
    $display("[vipslv] config done @%0t, START", $time);
    axi_lite_write(`REG_CTRL, 32'h5);                          // START + IRQ_EN

    fork
      begin wait (irq === 1'b1); $display("[vipslv] done irq @%0t", $time); end
      begin
        repeat (max_cycles) @(posedge clk);
        $display("[vipslv] ERROR: timeout (%0d cycles)", max_cycles);
      end
    join_any
    disable fork;

    $display("[vipslv] ERROR_CODE = %0d  ACCEPTED = %0d  STATUS = 0x%h",
             dut.st_error_code, dut.accepted, dut.st_status);
    repeat (50) @(posedge clk);
    $display("[vipslv] ==> review VIP protocol messages above (AXI4_* errors = protocol violation)");
    $finish;
  end

endmodule

