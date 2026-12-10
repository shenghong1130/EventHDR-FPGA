// ============================================================================
//  irq_bridge —— PS 侧"门铃"寄存器 + XDMA 用户中断(req/ack)桥
//
//  用途：
//    PS 写 DOORBELL(0x04) → 本模块拉高 usr_irq_req → XDMA 向 RC 发 MSI
//    XDMA 发出 MSI 后回 usr_irq_ack → 本模块撤销 req
//    超时未收到 ack → 强制撤销并计数（PS 可诊断）
//
//  寄存器（AXI4-Lite，基址 0xA000_1000，4 KB）：
//    0x00 RO  ID_VER        0x49515231 ("IRQ1")
//    0x04 WO  DOORBELL      写任意值触发一次 MSI；PENDING=1 时写入被忽略
//    0x08 RO  IRQ_SRC       bit0 = 门铃在飞 / bit1 = MSI 超时过
//    0x0C RW  IRQ_MASK      bit0 屏蔽门铃 / bit1 屏蔽超时上报
//    0x10 RO  PENDING       bit0 = 上一次 MSI 尚未完成（PS 据此避免重复敲）
//    0x14 RO  ACK_CNT       成功收到 ack 的累计次数
//    0x18 RO  TIMEOUT_CNT   req 未等到 ack 的累计次数
//
//  说明：
//    * 全部寄存器不依赖 IP 的 AXI 时钟域，直接挂 PS 的 pl_clk0（同一时钟域）。
//    * 单拍访问、无 outstanding，够 PS 用；不追求高吞吐。
// ============================================================================
`timescale 1ns / 1ps

module irq_bridge #(
    parameter integer C_S_AXI_ADDR_WIDTH = 12,          // 4 KB
    parameter integer TIMEOUT_CYCLES     = 10000        // ~105 us @95.24 MHz
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 s_axi_aclk CLK" *) (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME s_axi_aclk, ASSOCIATED_BUSIF S_AXI, ASSOCIATED_RESET s_axi_aresetn, FREQ_HZ 99999001, PHASE 0.0, CLK_DOMAIN efhi_axu11eg_clk_wiz_0_0_clk_out1" *)
    input  logic                            s_axi_aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 s_axi_aresetn RST" *) (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME s_axi_aresetn, POLARITY ACTIVE_LOW, INSERT_VIP 0" *)
    input  logic                            s_axi_aresetn,

    // ---------------- AXI4-Lite 从口 ----------------
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR" *)
  (* X_INTERFACE_PARAMETER = "XIL_INTERFACENAME S_AXI, DATA_WIDTH 32, PROTOCOL AXI4LITE, FREQ_HZ 99999001, ID_WIDTH 0, ADDR_WIDTH 12, AWUSER_WIDTH 0, ARUSER_WIDTH 0, WUSER_WIDTH 0, RUSER_WIDTH 0, BUSER_WIDTH 0, READ_WRITE_MODE READ_WRITE, HAS_BURST 0, HAS_LOCK 0, HAS_PROT 1, HAS_CACHE 0, HAS_QOS 0, HAS_REGION 0, HAS_WSTRB 1, HAS_BRESP 1, HAS_RRESP 1, SUPPORTS_NARROW_BURST 0, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 1, MAX_BURST_LENGTH 1, PHASE 0.0, CLK_DOMAIN efhi_axu11eg_clk_wiz_0_0_clk_out1, NUM_READ_THREADS 1, NUM_WRITE_THREADS 1, RUSER_BITS_PER_BYTE 0, WUSER_BITS_PER_BYTE 0, INSERT_VIP 0" *)
    input  logic [C_S_AXI_ADDR_WIDTH-1:0]   s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWPROT" *)
    input  logic [2:0]                      s_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *)
    input  logic                            s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *)
    output logic                            s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)
    input  logic [31:0]                     s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)
    input  logic [3:0]                      s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *)
    input  logic                            s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *)
    output logic                            s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)
    output logic [1:0]                      s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)
    output logic                            s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *)
    input  logic                            s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *)
    input  logic [C_S_AXI_ADDR_WIDTH-1:0]   s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARPROT" *)
    input  logic [2:0]                      s_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *)
    input  logic                            s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *)
    output logic                            s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)
    output logic [31:0]                     s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)
    output logic [1:0]                      s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)
    output logic                            s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)
    input  logic                            s_axi_rready,

    // ---------------- XDMA 用户中断 ----------------
    output logic                            usr_irq_req,
    input  logic                            usr_irq_ack
);

  // ---------------------------------------------------------------- 常量
  localparam logic [31:0] ID_VER = 32'h4951_5231;   // "IRQ1"

  localparam logic [11:0] A_ID       = 12'h000;
  localparam logic [11:0] A_DOORBELL = 12'h004;
  localparam logic [11:0] A_IRQ_SRC  = 12'h008;
  localparam logic [11:0] A_IRQ_MASK = 12'h00C;
  localparam logic [11:0] A_PENDING  = 12'h010;
  localparam logic [11:0] A_ACK_CNT  = 12'h014;
  localparam logic [11:0] A_TMO_CNT  = 12'h018;

  // ---------------------------------------------------------------- 状态
  reg  [1:0]  wstate;          // 0=idle 1=等 bready
  reg         req_q;           // usr_irq_req
  reg         pending_q;       // 门铃在飞
  reg  [31:0] ack_cnt_q;
  reg  [31:0] tmo_cnt_q;
  reg         tmo_flag_q;      // 曾经超时
  reg         mask_door_q;
  reg         mask_tmo_q;
  reg  [15:0] tmo_timer;
  reg         aw_hit, w_hit;
  reg  [11:0] aw_addr_q;

  wire wr_en   = aw_hit & w_hit & (wstate == 2'd0);
  wire [11:0] wr_addr = aw_addr_q;

  assign s_axi_awready = (wstate == 2'd0) & ~aw_hit;
  assign s_axi_wready  = (wstate == 2'd0) & ~w_hit;
  assign s_axi_bvalid  = (wstate == 2'd1);
  assign s_axi_bresp   = 2'b00;
  assign s_axi_rresp   = 2'b00;

  // ---------------------------------------------------------------- 写通道
  always @(posedge s_axi_aclk) begin
    if (!s_axi_aresetn) begin
      wstate     <= 2'd0;
      aw_hit     <= 1'b0;
      w_hit      <= 1'b0;
      aw_addr_q  <= 12'h0;
      req_q      <= 1'b0;
      pending_q  <= 1'b0;
      ack_cnt_q  <= 32'h0;
      tmo_cnt_q  <= 32'h0;
      tmo_flag_q <= 1'b0;
      mask_door_q<= 1'b0;
      mask_tmo_q <= 1'b0;
      tmo_timer  <= 16'h0;
    end else begin
      // ---- AW / W 收集
      if (s_axi_awvalid && s_axi_awready) begin
        aw_hit    <= 1'b1;
        aw_addr_q <= s_axi_awaddr[11:0];
      end
      if (s_axi_wvalid && s_axi_wready) w_hit <= 1'b1;

      // ---- 写操作
      if (wr_en) begin
        case (wr_addr)
          A_DOORBELL: begin
            // PENDING=0 且未被屏蔽时才真正发中断，避免重复敲门铃
            if (!pending_q && !mask_door_q) begin
              req_q     <= 1'b1;
              pending_q <= 1'b1;
              tmo_timer <= 16'h0;
            end
          end
          A_IRQ_MASK: begin
            mask_door_q <= s_axi_wdata[0];
            mask_tmo_q  <= s_axi_wdata[1];
          end
          default: ; // RO 寄存器写忽略
        endcase
        wstate <= 2'd1;                 // 等 bready
        aw_hit <= 1'b0;
        w_hit  <= 1'b0;
      end

      // ---- 写响应握手
      if (wstate == 2'd1 && s_axi_bready) wstate <= 2'd0;

      // ---- MSI req/ack 握手
      if (req_q) begin
        if (usr_irq_ack) begin          // XDMA 已发出 MSI
          req_q     <= 1'b0;
          pending_q <= 1'b0;
          ack_cnt_q <= ack_cnt_q + 32'd1;
          tmo_timer <= 16'h0;
        end else begin
          if (tmo_timer >= TIMEOUT_CYCLES[15:0]) begin
            req_q      <= 1'b0;         // 强制撤销，避免卡死
            pending_q  <= 1'b0;
            tmo_cnt_q  <= tmo_cnt_q + 32'd1;
            tmo_flag_q <= 1'b1;
            tmo_timer  <= 16'h0;
          end else begin
            tmo_timer <= tmo_timer + 16'd1;
          end
        end
      end else begin
        tmo_timer <= 16'h0;
      end
    end
  end

  assign usr_irq_req = req_q;

  // ---------------------------------------------------------------- 读通道
  reg         ar_hit;
  reg  [11:0] ar_addr_q;

  assign s_axi_arready = ~ar_hit && (s_axi_rvalid == 1'b0);

  always @(posedge s_axi_aclk) begin
    if (!s_axi_aresetn) begin
      ar_hit    <= 1'b0;
      ar_addr_q <= 12'h0;
      s_axi_rvalid <= 1'b0;
      s_axi_rdata  <= 32'h0;
    end else begin
      if (s_axi_arvalid && s_axi_arready) begin
        ar_hit    <= 1'b1;
        ar_addr_q <= s_axi_araddr[11:0];
      end
      if (ar_hit) begin
        case (ar_addr_q)
          A_ID:       s_axi_rdata <= ID_VER;
          A_IRQ_SRC:  s_axi_rdata <= {30'h0, (tmo_flag_q & ~mask_tmo_q), pending_q};
          A_IRQ_MASK: s_axi_rdata <= {30'h0, mask_tmo_q, mask_door_q};
          A_PENDING:  s_axi_rdata <= {31'h0, pending_q};
          A_ACK_CNT:  s_axi_rdata <= ack_cnt_q;
          A_TMO_CNT:  s_axi_rdata <= tmo_cnt_q;
          default:    s_axi_rdata <= 32'h0;
        endcase
        s_axi_rvalid <= 1'b1;
        ar_hit       <= 1'b0;
      end else if (s_axi_rvalid && s_axi_rready) begin
        s_axi_rvalid <= 1'b0;
      end
    end
  end

endmodule
