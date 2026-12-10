// ============================================================================
// tb_vip_mem_probe —— 验证 axi_vip_mem 的 mem_model 能否预填数据
//
//   目的（§163）：
//     板级 TB 一直无法给 PS DDR 预置事件数据（PS VIP 的 backdoor 与 AXI 前台
//     不共享，实测 ddrc 的 6 个读端口全部悬空 z/x）。
//     改用 Xilinx AXI VIP 的 SLAVE + memory model 替代 HP slave：
//
//       IP.m_axi_ev  ──►  axi_vip_mem（SLAVE, 256b/64b, 内置 mem_model）
//                         · start_slave() 自动产生 R 数据
//                         · mem_model 可通过 backdoor 预填
//
//   本 TB 只做一件事：往 mem_model 写一个已知值，然后发起一次 AXI 读，
//   看返回的数据是不是那个值。如果能，就说明这条路可行，可以集成到
//   tb_xsim_board.sv 里（用 force 接管 IP 的 m_axi_ev 端口，不改 BD）。
//
//   端口位宽（与 vip/axi_vip_mem/sim/axi_vip_mem.sv 一致）：
//     DATA_WIDTH 256, ADDR_WIDTH 64, ID_WIDTH 4
// ============================================================================
`timescale 1ns/1ps

import axi_vip_pkg::*;
import axi_vip_mem_pkg::*;

module tb_vip_mem_probe;

  // ---------------------------------------------------------------- 时钟复位
  logic clk = 1'b0, reset_n = 1'b0;
  always #5 clk = ~clk;                      // 100 MHz

  // ---------------------------------------------------------------- 读通道（TB 当 master）
  logic [3:0]   arid    = 4'd0;
  logic [63:0]  araddr  = 64'd0;
  logic [7:0]   arlen   = 8'd0;
  logic [2:0]   arsize  = 3'd5;              // 32 B/beat
  logic [1:0]   arburst = 2'd1;              // INCR
  logic         arvalid = 1'b0;
  logic         arready;

  logic [3:0]   rid;
  logic [255:0] rdata;
  logic [1:0]   rresp;
  logic         rlast;
  logic         rvalid;
  logic         rready  = 1'b1;

  // ---------------------------------------------------------------- 写通道（本 TB 不用）
  logic         awvalid = 1'b0;
  logic         wvalid  = 1'b0;
  logic         bready  = 1'b1;
  logic         awready, wready, bvalid;
  logic [3:0]   bid;
  logic [1:0]   bresp;

  // ---------------------------------------------------------------- SLAVE VIP
  axi_vip_mem u_slv (
    .aclk               (clk),
    .aresetn            (reset_n),

    .s_axi_awid         (4'd0),
    .s_axi_awaddr       (64'd0),
    .s_axi_awlen        (8'd0),
    .s_axi_awsize       (3'd5),
    .s_axi_awburst      (2'd1),
    .s_axi_awlock       (1'b0),
    .s_axi_awcache      (4'h0),
    .s_axi_awprot       (3'h0),
    .s_axi_awregion     (4'h0),
    .s_axi_awqos        (4'h0),
    .s_axi_awvalid      (awvalid),
    .s_axi_awready      (awready),

    .s_axi_wdata        (256'd0),
    .s_axi_wstrb        (32'h0),
    .s_axi_wlast        (1'b0),
    .s_axi_wvalid       (wvalid),
    .s_axi_wready       (wready),

    .s_axi_bid          (bid),
    .s_axi_bresp        (bresp),
    .s_axi_bvalid       (bvalid),
    .s_axi_bready       (bready),

    .s_axi_arid         (arid),
    .s_axi_araddr       (araddr),
    .s_axi_arlen        (arlen),
    .s_axi_arsize       (arsize),
    .s_axi_arburst      (arburst),
    .s_axi_arlock       (1'b0),
    .s_axi_arcache      (4'h0),
    .s_axi_arprot       (3'h0),
    .s_axi_arregion     (4'h0),
    .s_axi_arqos        (4'h0),
    .s_axi_arvalid      (arvalid),
    .s_axi_arready      (arready),

    .s_axi_rid          (rid),
    .s_axi_rdata        (rdata),
    .s_axi_rresp        (rresp),
    .s_axi_rlast        (rlast),
    .s_axi_rvalid       (rvalid),
    .s_axi_rready       (rready)
  );

  // ---------------------------------------------------------------- agent
  axi_vip_mem_slv_mem_t slv_agent;

  // ---------------------------------------------------------------- 读一拍（AR 握手 + 等 R）
  task automatic probe_read(input [63:0] addr, output [255:0] data, output logic ok);
    integer timeout;
    begin
      ok = 1'b0;
      data = 'x;
      @(posedge clk);
      araddr  <= addr;
      arid    <= 4'd1;
      arlen   <= 8'd0;
      arsize  <= 3'd5;
      arburst <= 2'd1;
      arvalid <= 1'b1;
      // 等 AR 握手
      timeout = 0;
      while (!arready && timeout < 1000) begin
        @(posedge clk);
        timeout = timeout + 1;
      end
      if (timeout >= 1000) begin
        $display("[probe] AR 握手超时 @0x%016h", addr);
        arvalid <= 1'b0;
        return;
      end
      @(posedge clk);
      arvalid <= 1'b0;
      // 等 R
      timeout = 0;
      while (!rvalid && timeout < 1000) begin
        @(posedge clk);
        timeout = timeout + 1;
      end
      if (timeout >= 1000) begin
        $display("[probe] R 数据超时 @0x%016h", addr);
        return;
      end
      data = rdata;
      ok   = 1'b1;
      @(posedge clk);
    end
  endtask

  // ---------------------------------------------------------------- 主流程
  initial begin
    logic [255:0] d1, d2;
    logic         k1, k2;

    reset_n = 1'b0;
    repeat (20) @(posedge clk);
    reset_n = 1'b1;
    repeat (10) @(posedge clk);

    // 启动 slave agent（自动响应读写）
    slv_agent = new("slv_agent", u_slv.inst.IF);
    slv_agent.set_agent_tag("EV_MEM");
    slv_agent.set_verbosity(0);
    slv_agent.start_slave();
    $display("[probe] ===== SLAVE VIP started =====");

    // ---- backdoor 预填 ----
    //  API（实测确认，来自 Fatal 报错提示）：
    //      task backdoor_memory_write(addr, data, strb);
    //        addr : 64 位字节地址，**必须 32 字节对齐**（DATA_WIDTH=256 ⇒ 32 B/beat）
    //        data : 256 位（= 32 字节）
    //        strb : 32 位字节使能（对应 32 字节）
    //      function backdoor_memory_read(addr);   // 单地址，返回 256 位
    //
    //  踩过的两个坑（记录以免重犯）：
    //    1) 没有 backdoor_memory_usage 这个字段 —— 写了会报
    //       "No field named 'backdoor_memory_usage'"
    //    2) 只传 2 个参数（addr,data）会报 Fatal：
    //       "Address offset (0x4) does not match strobes (0xffffffff)"
    //       ⇒ strb 必须和 addr 的 32 字节内偏移匹配
    $display("[probe] ---- backdoor_memory_write(addr, data, strb) ----");
    //  一次写满 32 B：data 低字节在 addr+0（小端，与 AXI 一致）
    slv_agent.mem_model.backdoor_memory_write(64'h0100_0000,
        256'h0000_0000_0000_0000_0000_0000_0000_0000_0000_0000_0000_A5A5_0004_A5A5_0003_A5A5_0002_A5A5_0001,
        32'hFFFF_FFFF);
    //  第二拍：偏移 32 B
    slv_agent.mem_model.backdoor_memory_write(64'h0100_0020,
        256'h0000_0000_0000_0000_0000_0000_0000_0000_0000_0000_0000_A5A5_0008_A5A5_0007_A5A5_0006_A5A5_0005,
        32'hFFFF_FFFF);
    $display("[probe] backdoor 写完成，等待稳定");
    repeat (5) @(posedge clk);
    //  立刻用 backdoor 读回自证（不走 AXI，最快确认写入是否生效）
    $display("[probe] backdoor 自读 @0x01000000 = 0x%064h", slv_agent.mem_model.backdoor_memory_read(64'h0100_0000));
    $display("[probe] backdoor 自读 @0x01000020 = 0x%064h", slv_agent.mem_model.backdoor_memory_read(64'h0100_0020));

    // ---- 读回验证 ----
    probe_read(64'h0100_0000, d1, k1);
    if (k1) $display("[probe] ★读 @0x0100_0000 = 0x%064h", d1);
    else    $display("[probe] ★读 @0x0100_0000 失败");

    probe_read(64'h0100_0040, d2, k2);
    if (k2) $display("[probe] ★读 @0x0100_0040 = 0x%064h", d2);
    else    $display("[probe] ★读 @0x0100_0040 失败");

    // ---- 判定 ----
    $display("[probe] ========================================");
    if (k1 && (d1[31:0] == 32'hA5A5_0001) && (d1[63:32] == 32'hA5A5_0002)) begin
      $display("[probe] RESULT: PASS —— mem_model backdoor 预填有效");
      $display("PROBE_PASS");
    end else if (k1) begin
      $display("[probe] RESULT: 读到了数据但不是预填值（mem_model backdoor 未生效）");
      $display("[probe]   期望 [31:0]=0xA5A50001  [63:32]=0xA5A50002");
      $display("PROBE_NOBACKDOOR");
    end else begin
      $display("[probe] RESULT: FAIL —— 读通路不通");
      $display("PROBE_FAIL");
    end
    $display("[probe] ========================================");
    $finish;
  end

  // 全局超时
  initial begin
    #50000;
    $display("[probe] 全局超时");
    $display("PROBE_TIMEOUT");
    $finish;
  end

endmodule
