// ============================================================================
//  axi_arb_3to1.sv —— 模拟真板 SmartConnect 的 3 SI → 1 MI 仲裁
//
//  ★为什么需要它：
//    仿真原架构是「3 个 AXI 主口 → 3 个独立 axi_slv_ram」，
//    每个从机的 ready 恒为 1（axi_slv_ram 明写 "ready 不依赖自身 valid"）
//    ⇒ 「多路抢同一个出口」这件事在仿真里从未存在过。
//    真板是 efhi_0/{M_AXI,M_AXI_EV,M_AXI_APS} → axi_smc_data 的 S00/S01/S02
//    → 唯一 M00_AXI → S_AXI_HP0_FPD，四路共享一个从设备。
//
//  ★仲裁策略（贴近 SmartConnect 的固定优先级 + 独占授权）：
//    · 读通道：授权一路后**独占**，透传 AR，直到收到 RLAST 才释放
//    · 写通道：授权一路后**独占**，透传 AW+W，直到收到 BVALID 才释放
//    · 释放后按轮询（round-robin）换下一路，避免固定优先级饿死
//
//  ★设计取舍：
//    没有做 ID 重映射 —— 因为独占授权期间只有一路在飞，
//    返回的 R/B 天然属于该路，不需要靠 ID 区分。
// ============================================================================
`timescale 1ns/1ps

module axi_arb_3to1 #(
  parameter int DATA_W = 256,
  parameter int ADDR_W = 64,
  parameter int ID_W   = 4
) (
  input  logic                clk,
  input  logic                reset_n,

  // ---------------- S0（主口：SC 读改写 + OUT 写）----------------
  input  logic [ID_W-1:0]     s0_awid,
  input  logic [ADDR_W-1:0]   s0_awaddr,
  input  logic [7:0]          s0_awlen,
  input  logic [2:0]          s0_awsize,
  input  logic [1:0]          s0_awburst,
  input  logic                s0_awvalid,
  output logic                s0_awready,
  input  logic [DATA_W-1:0]   s0_wdata,
  input  logic [DATA_W/8-1:0] s0_wstrb,
  input  logic                s0_wlast,
  input  logic                s0_wvalid,
  output logic                s0_wready,
  output logic [ID_W-1:0]     s0_bid,
  output logic [1:0]          s0_bresp,
  output logic                s0_bvalid,
  input  logic                s0_bready,
  input  logic [ID_W-1:0]     s0_arid,
  input  logic [ADDR_W-1:0]   s0_araddr,
  input  logic [7:0]          s0_arlen,
  input  logic [2:0]          s0_arsize,
  input  logic [1:0]          s0_arburst,
  input  logic                s0_arvalid,
  output logic                s0_arready,
  output logic [ID_W-1:0]     s0_rid,
  output logic [DATA_W-1:0]   s0_rdata,
  output logic [1:0]          s0_rresp,
  output logic                s0_rlast,
  output logic                s0_rvalid,
  input  logic                s0_rready,

  // ---------------- S1（主口：EV 事件读）----------------
  input  logic [ID_W-1:0]     s1_awid,
  input  logic [ADDR_W-1:0]   s1_awaddr,
  input  logic [7:0]          s1_awlen,
  input  logic [2:0]          s1_awsize,
  input  logic [1:0]          s1_awburst,
  input  logic                s1_awvalid,
  output logic                s1_awready,
  input  logic [DATA_W-1:0]   s1_wdata,
  input  logic [DATA_W/8-1:0] s1_wstrb,
  input  logic                s1_wlast,
  input  logic                s1_wvalid,
  output logic                s1_wready,
  output logic [ID_W-1:0]     s1_bid,
  output logic [1:0]          s1_bresp,
  output logic                s1_bvalid,
  input  logic                s1_bready,
  input  logic [ID_W-1:0]     s1_arid,
  input  logic [ADDR_W-1:0]   s1_araddr,
  input  logic [7:0]          s1_arlen,
  input  logic [2:0]          s1_arsize,
  input  logic [1:0]          s1_arburst,
  input  logic                s1_arvalid,
  output logic                s1_arready,
  output logic [ID_W-1:0]     s1_rid,
  output logic [DATA_W-1:0]   s1_rdata,
  output logic [1:0]          s1_rresp,
  output logic                s1_rlast,
  output logic                s1_rvalid,
  input  logic                s1_rready,

  // ---------------- S2（主口：APS 行读）----------------
  input  logic [ID_W-1:0]     s2_awid,
  input  logic [ADDR_W-1:0]   s2_awaddr,
  input  logic [7:0]          s2_awlen,
  input  logic [2:0]          s2_awsize,
  input  logic [1:0]          s2_awburst,
  input  logic                s2_awvalid,
  output logic                s2_awready,
  input  logic [DATA_W-1:0]   s2_wdata,
  input  logic [DATA_W/8-1:0] s2_wstrb,
  input  logic                s2_wlast,
  input  logic                s2_wvalid,
  output logic                s2_wready,
  output logic [ID_W-1:0]     s2_bid,
  output logic [1:0]          s2_bresp,
  output logic                s2_bvalid,
  input  logic                s2_bready,
  input  logic [ID_W-1:0]     s2_arid,
  input  logic [ADDR_W-1:0]   s2_araddr,
  input  logic [7:0]          s2_arlen,
  input  logic [2:0]          s2_arsize,
  input  logic [1:0]          s2_arburst,
  input  logic                s2_arvalid,
  output logic                s2_arready,
  output logic [ID_W-1:0]     s2_rid,
  output logic [DATA_W-1:0]   s2_rdata,
  output logic [1:0]          s2_rresp,
  output logic                s2_rlast,
  output logic                s2_rvalid,
  input  logic                s2_rready,

  // ---------------- M00（→ 唯一从设备）----------------
  output logic [ID_W-1:0]     m_awid,
  output logic [ADDR_W-1:0]   m_awaddr,
  output logic [7:0]          m_awlen,
  output logic [2:0]          m_awsize,
  output logic [1:0]          m_awburst,
  output logic                m_awvalid,
  input  logic                m_awready,
  output logic [DATA_W-1:0]   m_wdata,
  output logic [DATA_W/8-1:0] m_wstrb,
  output logic                m_wlast,
  output logic                m_wvalid,
  input  logic                m_wready,
  input  logic [ID_W-1:0]     m_bid,
  input  logic [1:0]          m_bresp,
  input  logic                m_bvalid,
  output logic                m_bready,
  output logic [ID_W-1:0]     m_arid,
  output logic [ADDR_W-1:0]   m_araddr,
  output logic [7:0]          m_arlen,
  output logic [2:0]          m_arsize,
  output logic [1:0]          m_arburst,
  output logic                m_arvalid,
  input  logic                m_arready,
  input  logic [ID_W-1:0]     m_rid,
  input  logic [DATA_W-1:0]   m_rdata,
  input  logic [1:0]          m_rresp,
  input  logic                m_rlast,
  input  logic                m_rvalid,
  output logic                m_rready,

  // ---------------- 观测计数（供 TB 打印）----------------
  output logic [31:0]         grant_cnt0,
  output logic [31:0]         grant_cnt1,
  output logic [31:0]         grant_cnt2
);

  // ------------------------------------------------------------------
  // 轮询指针：释放后从下一路开始找
  // ------------------------------------------------------------------
  logic [1:0] rr_ptr;

  // 授权路：0=S0, 1=S1, 2=S2, 3=空闲
  logic [1:0] rd_owner;
  logic [1:0] wr_owner;

  wire rd_idle = (rd_owner == 2'd3);
  wire wr_idle = (wr_owner == 2'd3);

  // 各路的请求（读只看 arvalid，写要求 awvalid 与 wvalid 都有）
  wire [2:0] ar_req = {s2_arvalid, s1_arvalid, s0_arvalid};
  wire [2:0] aw_req = {s2_awvalid, s1_awvalid, s0_awvalid};

  // 优先从 rr_ptr 开始找（简化：按固定顺序 + rr_ptr 决定起始）
  function automatic [1:0] pick3(input [2:0] req, input [1:0] start);
    case (start)
      2'd0: begin
        if (req[0])      pick3 = 2'd0;
        else if (req[1]) pick3 = 2'd1;
        else if (req[2]) pick3 = 2'd2;
        else             pick3 = 2'd3;
      end
      2'd1: begin
        if (req[1])      pick3 = 2'd1;
        else if (req[2]) pick3 = 2'd2;
        else if (req[0]) pick3 = 2'd0;
        else             pick3 = 2'd3;
      end
      default: begin
        if (req[2])      pick3 = 2'd2;
        else if (req[0]) pick3 = 2'd0;
        else if (req[1]) pick3 = 2'd1;
        else             pick3 = 2'd3;
      end
    endcase
  endfunction

  // ------------------------------------------------------------------
  // 读通道授权
  //   ★独占：一旦授权，保持到 RLAST（模拟 SmartConnect 一次服务一路）
  // ------------------------------------------------------------------
  wire [1:0] ar_pick = pick3(ar_req, rr_ptr);

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rd_owner   <= 2'd3;
      rr_ptr     <= 2'd0;
      grant_cnt0 <= '0;
      grant_cnt1 <= '0;
      grant_cnt2 <= '0;
    end else if (rd_idle) begin
      if (ar_pick != 2'd3) begin
        rd_owner <= ar_pick;
        case (ar_pick)
          2'd0: grant_cnt0 <= grant_cnt0 + 32'd1;
          2'd1: grant_cnt1 <= grant_cnt1 + 32'd1;
          default: grant_cnt2 <= grant_cnt2 + 32'd1;
        endcase
      end
    end else if (m_rvalid && m_rlast && m_rready) begin
      // 该路最后一拍返回 ⇒ 释放，并把轮询指针推到下一路
      rd_owner <= 2'd3;
      rr_ptr   <= (rd_owner == 2'd2) ? 2'd0 : (rd_owner + 2'd1);
    end
  end

  // 读通道数据通路
  always_comb begin
    // 默认：全部拉低
    m_arid   = '0; m_araddr = '0; m_arlen = '0; m_arsize = '0; m_arburst = '0;
    m_arvalid = 1'b0;
    m_rready  = 1'b0;
    s0_arready = 1'b0; s1_arready = 1'b0; s2_arready = 1'b0;
    s0_rid = '0; s0_rdata = '0; s0_rresp = '0; s0_rlast = 1'b0; s0_rvalid = 1'b0;
    s1_rid = '0; s1_rdata = '0; s1_rresp = '0; s1_rlast = 1'b0; s1_rvalid = 1'b0;
    s2_rid = '0; s2_rdata = '0; s2_rresp = '0; s2_rlast = 1'b0; s2_rvalid = 1'b0;

    case (rd_owner)
      2'd0: begin
        m_arid    = s0_arid;   m_araddr  = s0_araddr; m_arlen = s0_arlen;
        m_arsize  = s0_arsize; m_arburst = s0_arburst;
        m_arvalid = s0_arvalid;
        s0_arready = m_arready;
        m_rready   = s0_rready;
        s0_rid = m_rid; s0_rdata = m_rdata; s0_rresp = m_rresp;
        s0_rlast = m_rlast; s0_rvalid = m_rvalid;
      end
      2'd1: begin
        m_arid    = s1_arid;   m_araddr  = s1_araddr; m_arlen = s1_arlen;
        m_arsize  = s1_arsize; m_arburst = s1_arburst;
        m_arvalid = s1_arvalid;
        s1_arready = m_arready;
        m_rready   = s1_rready;
        s1_rid = m_rid; s1_rdata = m_rdata; s1_rresp = m_rresp;
        s1_rlast = m_rlast; s1_rvalid = m_rvalid;
      end
      2'd2: begin
        m_arid    = s2_arid;   m_araddr  = s2_araddr; m_arlen = s2_arlen;
        m_arsize  = s2_arsize; m_arburst = s2_arburst;
        m_arvalid = s2_arvalid;
        s2_arready = m_arready;
        m_rready   = s2_rready;
        s2_rid = m_rid; s2_rdata = m_rdata; s2_rresp = m_rresp;
        s2_rlast = m_rlast; s2_rvalid = m_rvalid;
      end
      default: ;   // 空闲：全部 0
    endcase
  end

  // ------------------------------------------------------------------
  // 写通道授权（同样独占，直到 BVALID）
  // ------------------------------------------------------------------
  wire [1:0] aw_pick = pick3(aw_req, rr_ptr);

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      wr_owner <= 2'd3;
    end else if (wr_idle) begin
      if (aw_pick != 2'd3) wr_owner <= aw_pick;
    end else if (m_bvalid && m_bready) begin
      wr_owner <= 2'd3;
    end
  end

  always_comb begin
    m_awid = '0; m_awaddr = '0; m_awlen = '0; m_awsize = '0; m_awburst = '0;
    m_awvalid = 1'b0;
    m_wdata = '0; m_wstrb = '0; m_wlast = 1'b0; m_wvalid = 1'b0;
    m_bready = 1'b1;   // 始终接收 B（只有授权路会产生 B）

    s0_awready = 1'b0; s0_wready = 1'b0;
    s0_bid = '0; s0_bresp = '0; s0_bvalid = 1'b0;
    s1_awready = 1'b0; s1_wready = 1'b0;
    s1_bid = '0; s1_bresp = '0; s1_bvalid = 1'b0;
    s2_awready = 1'b0; s2_wready = 1'b0;
    s2_bid = '0; s2_bresp = '0; s2_bvalid = 1'b0;

    case (wr_owner)
      2'd0: begin
        m_awid = s0_awid; m_awaddr = s0_awaddr; m_awlen = s0_awlen;
        m_awsize = s0_awsize; m_awburst = s0_awburst;
        m_awvalid = s0_awvalid;
        s0_awready = m_awready;
        m_wdata = s0_wdata; m_wstrb = s0_wstrb; m_wlast = s0_wlast;
        m_wvalid = s0_wvalid;
        s0_wready = m_wready;
        s0_bid = m_bid; s0_bresp = m_bresp; s0_bvalid = m_bvalid;
      end
      2'd1: begin
        m_awid = s1_awid; m_awaddr = s1_awaddr; m_awlen = s1_awlen;
        m_awsize = s1_awsize; m_awburst = s1_awburst;
        m_awvalid = s1_awvalid;
        s1_awready = m_awready;
        m_wdata = s1_wdata; m_wstrb = s1_wstrb; m_wlast = s1_wlast;
        m_wvalid = s1_wvalid;
        s1_wready = m_wready;
        s1_bid = m_bid; s1_bresp = m_bresp; s1_bvalid = m_bvalid;
      end
      2'd2: begin
        m_awid = s2_awid; m_awaddr = s2_awaddr; m_awlen = s2_awlen;
        m_awsize = s2_awsize; m_awburst = s2_awburst;
        m_awvalid = s2_awvalid;
        s2_awready = m_awready;
        m_wdata = s2_wdata; m_wstrb = s2_wstrb; m_wlast = s2_wlast;
        m_wvalid = s2_wvalid;
        s2_wready = m_wready;
        s2_bid = m_bid; s2_bresp = m_bresp; s2_bvalid = m_bvalid;
      end
      default: ;
    endcase
  end

endmodule
