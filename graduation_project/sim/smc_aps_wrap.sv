// =============================================================================
// smc_aps_wrap.sv —— 在 APS 读通道上插入板上同款 SmartConnect（256→128 位宽转换）
//
//   目的：复现板上拓扑。板上 APS 读走
//         DataMover#2 → axi_smc_data_0(S00 256b) → M00 128b → PS DDR(HP0 128b)
//   而仿真里 u_ddr_aps 是 256 位直连，**没有任何位宽转换**。
//
//   用法：把 TB 里 u_ddr_aps 的模块名从 axi_slv_ram 改成 smc_aps_wrap，
//         其余端口连接完全不变（本模块端口与 axi_slv_ram 同名同宽）。
//
//   内部：
//     S00_AXI  ← 外部 256 位（DUT 的 m_axi_aps_*）
//     S01/S02  ← 只读口，tie-off（本实验不用）
//     M00_AXI  → 128 位 → axi_slv_ram #(DATA_W=128)
//     128 位存储口 → 适配回 TB 的 32B 粒度 mem 接口
// =============================================================================
`timescale 1ns / 1ps

module smc_aps_wrap #(
    parameter int DATA_W = 256,
    parameter int ADDR_W = 64,
    parameter int ID_W   = 6,
    parameter int STB_W  = DATA_W / 8,
    parameter int MAXQ   = 16
) (
    input  logic              clk,
    input  logic              reset_n,

    input  logic [ID_W-1:0]   s_awid,
    input  logic [ADDR_W-1:0] s_awaddr,
    input  logic [7:0]        s_awlen,
    input  logic [2:0]        s_awsize,
    input  logic [1:0]        s_awburst,
    input  logic              s_awvalid,
    output logic              s_awready,

    input  logic [DATA_W-1:0] s_wdata,
    input  logic [STB_W-1:0]  s_wstrb,
    input  logic              s_wlast,
    input  logic              s_wvalid,
    output logic              s_wready,

    output logic [ID_W-1:0]   s_bid,
    output logic [1:0]        s_bresp,
    output logic              s_bvalid,
    input  logic              s_bready,

    input  logic [ID_W-1:0]   s_arid,
    input  logic [ADDR_W-1:0] s_araddr,
    input  logic [7:0]        s_arlen,
    input  logic [2:0]        s_arsize,
    input  logic [1:0]        s_arburst,
    input  logic              s_arvalid,
    output logic              s_arready,

    output logic [ID_W-1:0]   s_rid,
    output logic [DATA_W-1:0] s_rdata,
    output logic [1:0]        s_rresp,
    output logic              s_rlast,
    output logic              s_rvalid,
    input  logic              s_rready,

    // 存储器口（与 axi_slv_ram 相同语义：32B 对齐）
    output logic              mem_wr_en,
    output logic [ADDR_W-1:0] mem_wr_addr,
    output logic [DATA_W-1:0] mem_wr_data,
    output logic [STB_W-1:0]  mem_wr_strb,
    output logic [ADDR_W-1:0] mem_rd_addr,
    input  logic [DATA_W-1:0] mem_rd_data
);

  logic [5:0] awid6, arid6, bid6, rid6;
  assign awid6 = {{(6-ID_W){1'b0}}, s_awid};
  assign arid6 = {{(6-ID_W){1'b0}}, s_arid};
  assign s_bid = bid6[ID_W-1:0];
  assign s_rid = rid6[ID_W-1:0];

  // ---------------- M00 侧（128 位） ----------------
  logic [48:0]  m_awaddr, m_araddr;
  logic [7:0]   m_awlen,  m_arlen;
  logic [2:0]   m_awsize, m_arsize;
  logic [1:0]   m_awburst,m_arburst;
  logic         m_awlock, m_arlock;
  logic [3:0]   m_awcache,m_arcache;
  logic [2:0]   m_awprot, m_arprot;
  logic [3:0]   m_awqos,  m_arqos;
  logic         m_awvalid,m_awready, m_wlast, m_wvalid, m_wready;
  logic [127:0] m_wdata;
  logic [15:0]  m_wstrb;
  logic [1:0]   m_bresp;
  logic         m_bvalid, m_bready;
  logic         m_arvalid,m_arready;
  logic [127:0] m_rdata;
  logic [1:0]   m_rresp;
  logic         m_rlast, m_rvalid, m_rready;

  // ---------------- 128 位存储口 ----------------
  logic          r128_wr_en;
  logic [63:0]   r128_wr_addr;
  logic [127:0]  r128_wr_data;
  logic [15:0]   r128_wr_strb;
  logic [63:0]   r128_rd_addr;
  logic [127:0]  r128_rd_data;

  assign r128_rd_data = r128_rd_addr[4] ? mem_rd_data[255:128] : mem_rd_data[127:0];
  assign mem_rd_addr  = {r128_rd_addr[ADDR_W-1:5], 5'b0};

  assign mem_wr_en    = r128_wr_en;
  assign mem_wr_addr  = {r128_wr_addr[ADDR_W-1:5], 5'b0};
  assign mem_wr_data  = r128_wr_addr[4] ? {r128_wr_data, 128'd0} : {128'd0, r128_wr_data};
  assign mem_wr_strb  = r128_wr_addr[4] ? {r128_wr_strb, 16'd0}  : {16'd0, r128_wr_strb};

  // ---------------- 板上同款 SmartConnect ----------------
  system_axi_smc_data_0 u_smc (
      .aclk(clk),
      .aresetn(reset_n),

      // S00：外部 256 位主口（读写）
      .S00_AXI_awid(awid6), .S00_AXI_awaddr(s_awaddr), .S00_AXI_awlen(s_awlen),
      .S00_AXI_awsize(s_awsize), .S00_AXI_awburst(s_awburst), .S00_AXI_awlock(1'b0),
      .S00_AXI_awcache(4'd0), .S00_AXI_awprot(3'd0), .S00_AXI_awqos(4'd0),
      .S00_AXI_awvalid(s_awvalid), .S00_AXI_awready(s_awready),
      .S00_AXI_wdata(s_wdata), .S00_AXI_wstrb(s_wstrb), .S00_AXI_wlast(s_wlast),
      .S00_AXI_wvalid(s_wvalid), .S00_AXI_wready(s_wready),
      .S00_AXI_bid(bid6), .S00_AXI_bresp(s_bresp), .S00_AXI_bvalid(s_bvalid), .S00_AXI_bready(s_bready),
      .S00_AXI_arid(arid6), .S00_AXI_araddr(s_araddr), .S00_AXI_arlen(s_arlen),
      .S00_AXI_arsize(s_arsize), .S00_AXI_arburst(s_arburst), .S00_AXI_arlock(1'b0),
      .S00_AXI_arcache(4'd0), .S00_AXI_arprot(3'd0), .S00_AXI_arqos(4'd0),
      .S00_AXI_arvalid(s_arvalid), .S00_AXI_arready(s_arready),
      .S00_AXI_rid(rid6), .S00_AXI_rdata(s_rdata), .S00_AXI_rresp(s_rresp),
      .S00_AXI_rlast(s_rlast), .S00_AXI_rvalid(s_rvalid), .S00_AXI_rready(s_rready),

      // S01 / S02：只读口 tie-off
      .S01_AXI_arid(6'd0), .S01_AXI_araddr(64'd0), .S01_AXI_arlen(8'd0),
      .S01_AXI_arsize(3'd0), .S01_AXI_arburst(2'd0), .S01_AXI_arlock(1'b0),
      .S01_AXI_arcache(4'd0), .S01_AXI_arprot(3'd0), .S01_AXI_arqos(4'd0),
      .S01_AXI_arvalid(1'b0), .S01_AXI_arready(),
      .S01_AXI_rid(), .S01_AXI_rdata(), .S01_AXI_rresp(),
      .S01_AXI_rlast(), .S01_AXI_rvalid(), .S01_AXI_rready(1'b0),

      .S02_AXI_arid(6'd0), .S02_AXI_araddr(64'd0), .S02_AXI_arlen(8'd0),
      .S02_AXI_arsize(3'd0), .S02_AXI_arburst(2'd0), .S02_AXI_arlock(1'b0),
      .S02_AXI_arcache(4'd0), .S02_AXI_arprot(3'd0), .S02_AXI_arqos(4'd0),
      .S02_AXI_arvalid(1'b0), .S02_AXI_arready(),
      .S02_AXI_rid(), .S02_AXI_rdata(), .S02_AXI_rresp(),
      .S02_AXI_rlast(), .S02_AXI_rvalid(), .S02_AXI_rready(1'b0),

      // M00：128 位
      .M00_AXI_awaddr(m_awaddr), .M00_AXI_awlen(m_awlen), .M00_AXI_awsize(m_awsize),
      .M00_AXI_awburst(m_awburst), .M00_AXI_awlock(m_awlock), .M00_AXI_awcache(m_awcache),
      .M00_AXI_awprot(m_awprot), .M00_AXI_awqos(m_awqos),
      .M00_AXI_awvalid(m_awvalid), .M00_AXI_awready(m_awready),
      .M00_AXI_wdata(m_wdata), .M00_AXI_wstrb(m_wstrb), .M00_AXI_wlast(m_wlast),
      .M00_AXI_wvalid(m_wvalid), .M00_AXI_wready(m_wready),
      .M00_AXI_bresp(m_bresp), .M00_AXI_bvalid(m_bvalid), .M00_AXI_bready(m_bready),
      .M00_AXI_araddr(m_araddr), .M00_AXI_arlen(m_arlen), .M00_AXI_arsize(m_arsize),
      .M00_AXI_arburst(m_arburst), .M00_AXI_arlock(m_arlock), .M00_AXI_arcache(m_arcache),
      .M00_AXI_arprot(m_arprot), .M00_AXI_arqos(m_arqos),
      .M00_AXI_arvalid(m_arvalid), .M00_AXI_arready(m_arready),
      .M00_AXI_rdata(m_rdata), .M00_AXI_rresp(m_rresp),
      .M00_AXI_rlast(m_rlast), .M00_AXI_rvalid(m_rvalid), .M00_AXI_rready(m_rready)
  );

  // ---------------- 128 位从设备 ----------------
  axi_slv_ram #(
      .DATA_W(128), .ADDR_W(ADDR_W), .ID_W(1), .MAXQ(MAXQ)
  ) u_ram128 (
      .clk(clk), .reset_n(reset_n),
      .s_awid(1'd0), .s_awaddr({15'd0, m_awaddr}), .s_awlen(m_awlen),
      .s_awsize(m_awsize), .s_awburst(m_awburst),
      .s_awvalid(m_awvalid), .s_awready(m_awready),
      .s_wdata(m_wdata), .s_wstrb(m_wstrb), .s_wlast(m_wlast),
      .s_wvalid(m_wvalid), .s_wready(m_wready),
      .s_bid(), .s_bresp(m_bresp), .s_bvalid(m_bvalid), .s_bready(m_bready),
      .s_arid(1'd0), .s_araddr({15'd0, m_araddr}), .s_arlen(m_arlen),
      .s_arsize(m_arsize), .s_arburst(m_arburst),
      .s_arvalid(m_arvalid), .s_arready(m_arready),
      .s_rid(), .s_rdata(m_rdata), .s_rresp(m_rresp), .s_rlast(m_rlast),
      .s_rvalid(m_rvalid), .s_rready(m_rready),
      .mem_wr_en(r128_wr_en), .mem_wr_addr(r128_wr_addr), .mem_wr_data(r128_wr_data),
      .mem_wr_strb(r128_wr_strb),
      .mem_rd_addr(r128_rd_addr), .mem_rd_data(r128_rd_data)
  );

endmodule
