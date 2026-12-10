// ============================================================================
// tb_efhi_preprocess —— 端到端仿真：AXI4 从设备 DDR 模型 + golden 逐字节比对
//
//   流程：
//     1) events_event2d.bin -> DDR 模型（EVT_BASE）
//     2) 扫描记录求 t0 = min(t)（与 gen_golden.py 的 t0 口径一致）
//     3) AXI4-Lite 配置寄存器（窗口 / EVT_ADDR / REC_COUNT / 地址 / NUM_ENGINES）
//     4) START（含 IRQ_EN）-> 等待完成中断（或超时）
//     5) 读状态 + 分层比对：
//          event_int8_hwc.bin  vs  mem[EVENT_OUT_BASE]   （最终输出）
//          voxel_q12_hwc.bin   vs  mem[SCRATCH_A_BASE]   （中间级 Q12 体素）
//
//   运行：+GOLDEN_DIR=<dir> +MAX_CYCLES=<n>
//     iverilog -g2012 -I rtl/rtl -o build/tb_e2e.vvp rtl/rtl/*.sv rtl/tb/tb_efhi_preprocess.sv
//     vvp build/tb_e2e.vvp +GOLDEN_DIR=out_golden_small
// ============================================================================
`timescale 1ns/1ps
`include "efhi_preprocess_defs.svh"

// Xilinx AXI VIP 官方用法（见 exdes_tb_sv）：必须 import 包并创建 agent；
// PASS_THROUGH 模式对应 axi_vip_slv_passthrough_t + start_monitor()。
import axi_vip_pkg::*;
import axi_vip_slv_pkg::*;

module tb_efhi_vip;

  // ---------------------------------------------------------------- 时钟/复位
  logic clk = 1'b0;
  logic reset_n = 1'b0;
  always #5 clk = ~clk;                        // 100 MHz
  initial begin
    reset_n = 1'b0;
    repeat (20) @(posedge clk);
    reset_n = 1'b1;
  end

  // ---------------------------------------------------------------- VIP 监视器（官方用法）
  //   仅实例化 RTL wrapper 时 VIP 的 agent 从未创建（日志 "Found at Path..." 正是官方
  //   用来定位层级路径的调试提示）-> 监视器收集的事务无人消费。官方 example 要求：
  //   new 出 passthrough agent 并 start_monitor()。
  axi_vip_slv_passthrough_t pt_agent;
  axi_monitor_transaction   pt_tr;         // monitor 事务句柄（消费用；复用不新建）
  initial begin
    pt_agent = new("passthrough vip agent", u_axi_vip.inst.IF);
    pt_agent.set_agent_tag("Passthrough VIP");
    pt_agent.set_verbosity(0);
    pt_agent.start_monitor();
    $display("[tb] VIP passthrough agent created & monitor started @%0t", $time);
    // 官方用法第三步：**消费** monitor 收集的事务（example 里的 item_collected_port.get）。
    //   不消费 -> 内部 FIFO 无限堆积 -> 内存持续增长（实测：无 agent 62.7 MB、有 agent 不消费 540 MB 后分配失败）。
    //   协议检查由 VIP 的 PC 独立完成，这里丢弃事务不影响检查结果。句柄复用，避免自身制造新对象。
    pt_tr = new("passthrough monitor transaction");
    forever pt_agent.monitor.item_collected_port.get(pt_tr);
  end

  // ---------------------------------------------------------------- 吞吐基线打点
  //   模块级 always（不受 initial 内 disable fork 影响）；记录各阶段首个进入拍的自由运行 cycle 数。
  int perf_c = 0, perf_c_evt = 0, perf_c_scan = 0, perf_c_ldr = 0, perf_c_done = 0;
  always @(posedge clk) begin
    perf_c <= perf_c + 1;
    case (dut.tstate)
      3'd1: if (perf_c_evt  == 0) perf_c_evt  <= perf_c;
      3'd2: if (perf_c_scan == 0) perf_c_scan <= perf_c;
      3'd3: if (perf_c_ldr  == 0) perf_c_ldr  <= perf_c;
      3'd4: if (perf_c_done == 0) perf_c_done <= perf_c;
      default: ;
    endcase
  end

  // ---------------------------------------------------------------- DDR 模型
  //   默认（ModelSim 全量回归）：21 MB，完整布局（含 APS/LDR）
  //   +define+TB_TINY（xsim/VIP 流程）：14 MB，紧凑布局 + 极小事件样本
  //     —— xsim 的仿真内存受限（实测 >~24 MB 分配失败），且 LDR 不参与该流程。
  //     另：比对已改为分块读（无整块缓冲），scratch B 复用 A 面。
`ifdef TB_TINY
  localparam int MEM_BYTES = 12*1024*1024;     // scratch 9.6MB 必须完整容纳（否则越界读 X）
`else
  localparam int MEM_BYTES = 21*1024*1024;
`endif
  logic [7:0] mem [0:MEM_BYTES-1];

  // DDR 模型上电清零（真实系统由 PS 分配/清零；scratch 必须从 0 开始累加）
  initial for (int i = 0; i < MEM_BYTES; i++) mem[i] = 8'h00;

`ifdef TB_TINY
  // 极紧凑布局：各区域互相重叠（**仅用于 xsim + VIP 的协议检查**，不做数据正确性比对）。
  //   原因：xsim 仿真对象内存上限 ~24 MB，容不下 9.6 MB 的 scratch 数组。
  //   协议（握手/字节通道/burst 边界/背压）仍被 VIP 全程检查，与数据内容无关。
  localparam [63:0] EVT_BASE       = 64'h0000_0000;   // 事件记录（tiny 样本仅 4.8 KB）
  localparam [63:0] EVENT_OUT_BASE = 64'h0001_0000;   // 输出（与 scratch 部分重叠，无妨）
  localparam [63:0] LDR_OUT_BASE   = 64'h0001_0000;
  localparam [63:0] APS_BASE       = 64'h0001_0000;
  localparam [63:0] SCRATCH_A_BASE = 64'h0020_0000;   // 2 MB 处 + 9.6 MB -> 11.6 MB（范围必须完整）
  localparam [63:0] SCRATCH_B_BASE = 64'h0020_0000;   // 复用 A 面
`else
  // 完整布局（含 APS 帧 2.76 MB 与 LDR 输出）
  localparam [63:0] EVT_BASE       = 64'h0000_0000;   // 0 MB     + 事件记录（≤4 MB）
  localparam [63:0] EVENT_OUT_BASE = 64'h0040_0000;   // 4 MB     + 2.4 MB -> 6.4 MB
  localparam [63:0] LDR_OUT_BASE   = 64'h0068_0000;   // 6.5 MB   + 1.44 MB -> 7.94 MB
  localparam [63:0] APS_BASE       = 64'h0080_0000;   // 8 MB     + 2.76 MB -> 10.76 MB
  localparam [63:0] SCRATCH_A_BASE = 64'h00B0_0000;   // 11 MB    + 9.6 MB -> 20.6 MB
  localparam [63:0] SCRATCH_B_BASE = 64'h00B0_0000;   // 复用 A 面（内存受限；ping-pong 已在 32MB 版验证）
`endif

  // ---------------------------------------------------------------- AXI4-Lite（TB 为发起端）
  logic [11:0] s_awaddr  = '0;
  logic        s_awvalid = 1'b0;
  logic        s_awready;
  logic [31:0] s_wdata   = '0;
  logic [3:0]  s_wstrb   = 4'hF;
  logic        s_wvalid  = 1'b0;
  logic        s_wready;
  logic [1:0]  s_bresp;
  logic        s_bvalid;
  logic        s_bready  = 1'b1;
  logic [11:0] s_araddr  = '0;
  logic        s_arvalid = 1'b0;
  logic        s_arready;
  logic [31:0] s_rdata;
  logic [1:0]  s_rresp;
  logic        s_rvalid;
  logic        s_rready  = 1'b1;

  // ---------------------------------------------------------------- AXI4 主口（DUT 为发起端）
  logic [3:0]   m_awid;   logic [63:0] m_awaddr;  logic [7:0]  m_awlen;
  logic [2:0]   m_awsize; logic [1:0]  m_awburst; logic        m_awvalid;
  logic         m_awready;
  logic [255:0] m_wdata;  logic [31:0] m_wstrb;   logic        m_wlast, m_wvalid;
  logic         m_wready;
  logic [3:0]   m_bid;    logic [1:0]  m_bresp;   logic        m_bvalid;
  logic         m_bready;
  logic [3:0]   m_arid;   logic [63:0] m_araddr;  logic [7:0]  m_arlen;
  logic [2:0]   m_arsize; logic [1:0]  m_arburst; logic        m_arvalid;
  logic         m_arready;
  logic [3:0]   m_rid;    logic [255:0] m_rdata;  logic [1:0]  m_rresp;
  logic         m_rlast, m_rvalid;
  logic         m_rready;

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

  // ================================================================ AXI4 从设备：读通道

  // ================================================================ AXI VIP锛圥ASS_THROUGH 鍗忚妫€鏌ワ級
  //   DUT.M_AXI(m_*) 鈫?VIP.s_axi 鉄?閫忎紶 + 鑷姩鍗忚妫€鏌?鉄?VIP.m_axi(v_*) 鈫?浠庤澶囨ā鍨?
  //   v_* 涓€寰嬩笉缁欏垵鍊硷細鐢?VIP 杈撳嚭鎴栧叾涓嬫父 assign 椹卞姩锛岄伩鍏?xvlog 9491 鍙岄噸椹卞姩
  logic [3:0]   v_awid, v_arid, v_bid, v_rid;
  logic [63:0]  v_awaddr, v_araddr;
  logic [7:0]   v_awlen, v_arlen;
  logic [2:0]   v_awsize, v_awprot, v_arsize, v_arprot;
  logic [1:0]   v_awburst, v_arburst;
  logic         v_awlock, v_awvalid, v_awready, v_arlock, v_arvalid, v_arready;
  logic [3:0]   v_awcache, v_awqos, v_awregion, v_arcache, v_arqos, v_arregion;
  logic [255:0] v_wdata, v_rdata;
  logic [31:0]  v_wstrb;
  logic         v_wlast, v_wvalid, v_wready;
  logic [1:0]   v_bresp, v_rresp;
  logic         v_bvalid, v_bready, v_rlast, v_rvalid, v_rready;

  axi_vip_slv u_axi_vip (
    .aclk(clk), .aresetn(reset_n),
    .s_axi_awid(m_awid), .s_axi_awaddr(m_awaddr), .s_axi_awlen(m_awlen),
    .s_axi_awsize(m_awsize), .s_axi_awburst(m_awburst), .s_axi_awlock(1'b0),
    .s_axi_awcache(4'h0), .s_axi_awprot(3'h0), .s_axi_awregion(4'h0), .s_axi_awqos(4'h0),
    .s_axi_awvalid(m_awvalid), .s_axi_awready(m_awready),
    .s_axi_wdata(m_wdata), .s_axi_wstrb(m_wstrb), .s_axi_wlast(m_wlast),
    .s_axi_wvalid(m_wvalid), .s_axi_wready(m_wready),
    .s_axi_bid(m_bid), .s_axi_bresp(m_bresp), .s_axi_bvalid(m_bvalid), .s_axi_bready(m_bready),
    .s_axi_arid(m_arid), .s_axi_araddr(m_araddr), .s_axi_arlen(m_arlen),
    .s_axi_arsize(m_arsize), .s_axi_arburst(m_arburst), .s_axi_arlock(1'b0),
    .s_axi_arcache(4'h0), .s_axi_arprot(3'h0), .s_axi_arregion(4'h0), .s_axi_arqos(4'h0),
    .s_axi_arvalid(m_arvalid), .s_axi_arready(m_arready),
    .s_axi_rid(m_rid), .s_axi_rdata(m_rdata), .s_axi_rresp(m_rresp),
    .s_axi_rlast(m_rlast), .s_axi_rvalid(m_rvalid), .s_axi_rready(m_rready),
    .m_axi_awid(v_awid), .m_axi_awaddr(v_awaddr), .m_axi_awlen(v_awlen),
    .m_axi_awsize(v_awsize), .m_axi_awburst(v_awburst), .m_axi_awlock(v_awlock),
    .m_axi_awcache(v_awcache), .m_axi_awprot(v_awprot), .m_axi_awregion(v_awregion), .m_axi_awqos(v_awqos),
    .m_axi_awvalid(v_awvalid), .m_axi_awready(v_awready),
    .m_axi_wdata(v_wdata), .m_axi_wstrb(v_wstrb), .m_axi_wlast(v_wlast),
    .m_axi_wvalid(v_wvalid), .m_axi_wready(v_wready),
    .m_axi_bid(v_bid), .m_axi_bresp(v_bresp), .m_axi_bvalid(v_bvalid), .m_axi_bready(v_bready),
    .m_axi_arid(v_arid), .m_axi_araddr(v_araddr), .m_axi_arlen(v_arlen),
    .m_axi_arsize(v_arsize), .m_axi_arburst(v_arburst), .m_axi_arlock(v_arlock),
    .m_axi_arcache(v_arcache), .m_axi_arprot(v_arprot), .m_axi_arregion(v_arregion), .m_axi_arqos(v_arqos),
    .m_axi_arvalid(v_arvalid), .m_axi_arready(v_arready),
    .m_axi_rid(v_rid), .m_axi_rdata(v_rdata), .m_axi_rresp(v_rresp),
    .m_axi_rlast(v_rlast), .m_axi_rvalid(v_rvalid), .m_axi_rready(v_rready)
  );

  // 鍏抽棴 Xilinx IP 椋庢牸妫€鏌ワ紙UG1037/PG101锛氶拡瀵?Xilinx IP 鐨勫浣?READY 杈撳嚭鏃跺簭锛夛紝
  // 淇濈暀 AXI 瑙勮寖锛圓RM锛夊崗璁鏌モ€斺€旀垜浠殑浠庤澶囨ā鍨嬫槸妯℃嫙 DDR锛屼笉閫傜敤鍓嶈€呫€?
  initial begin
    @(negedge reset_n);
    @(posedge reset_n);
    repeat (2) @(posedge clk);
    u_axi_vip.inst.IF.clr_xilinx_slave_ready_check();
    u_axi_vip.inst.IF.set_xilinx_reset_check_to_warn();
  end
  logic        r_active = 1'b0;
  logic        ar_hs_q  = 1'b0;                // AR 握手延迟 1 拍（随之给出首个 beat）
  logic [63:0] r_addr   = 64'h0;
  logic [2:0]  r_size   = 3'h0;
  logic [8:0]  r_cnt    = 9'h0;                // 剩余 beat 数
  logic [8:0]  r_bytes  = 9'h20;               // 每 beat 字节数 = 1<<size
  int unsigned rd_base;

  assign v_arready = ~r_active & ~ar_hs_q;
  assign v_rid     = 4'h0;
  assign v_rresp   = 2'b00;
  assign v_rvalid  = r_active;
  assign v_rlast   = r_active && (r_cnt == 9'd1);

  always_comb begin
    logic [4:0] lane;
    rd_base = r_addr[25:0];
    lane    = r_addr[4:0];                     // beat 起始字节通道（4B 对齐，AXI4 窄传输规则）
    v_rdata = 256'h0;
    if (r_active)
      for (int i = 0; i < 32; i++)
        if (i < int'(r_bytes))
          v_rdata[(lane + i)*8 +: 8] = mem[rd_base + i];   // 数据放在请求地址对应的通道
  end

  always_ff @(posedge clk) begin
    ar_hs_q <= v_arvalid && v_arready;         // 握手；下一拍给出首个 beat
    if (ar_hs_q && !r_active) begin            // 仅加载一次（避免握手重复触发重复加载）
      r_active <= 1'b1;
      r_addr   <= v_araddr;
      r_size   <= v_arsize;
      r_bytes  <= 9'd1 << v_arsize;
      r_cnt    <= 9'(v_arlen) + 9'd1;
    end else if (r_active && v_rready) begin
      r_addr <= r_addr + 64'(r_bytes);
      if (r_cnt == 9'd1) r_active <= 1'b0;
      else               r_cnt    <= r_cnt - 9'd1;
    end
  end

  // ================================================================ AXI4 从设备：写通道
  logic        w_active = 1'b0;
  logic [63:0] w_addr   = 64'h0;
  logic [8:0]  w_bytes  = 9'h20;
  logic        b_valid  = 1'b0;
  int unsigned wr_base;

  // AXI 事务计数（诊断）
  int w_txn_cnt = 0;
  int r_txn_cnt = 0;
  int ar_cnt = 0;                      // AR 握手次数
  int beat_cnt_tb = 0;                 // 实际交付的读 beat 数
  logic [63:0] ar_h_addr [0:15];       // 最近 16 个 AR 地址（环形）
  int          ar_h_ptr = 0;
  int nz_cnt = 0;
  logic [63:0] last_waddr = 64'h0;
  logic [255:0] last_wdata = 256'h0;
  logic [31:0]  last_wstrb = 32'h0;
  always @(posedge clk) begin
    if (v_awvalid && v_awready) begin w_txn_cnt++; last_waddr <= v_awaddr; end
    if (v_arvalid && v_arready) begin
      r_txn_cnt++; ar_cnt++;
      ar_h_addr[ar_h_ptr] <= v_araddr;
      ar_h_ptr = (ar_h_ptr + 1) % 16;
    end
    if (r_active && v_rready) beat_cnt_tb++;
    if (w_active && v_wvalid && v_wready) begin
      last_wdata <= v_wdata;
      last_wstrb <= v_wstrb;
    end
  end

  assign v_awready = ~w_active && ~b_valid;
  assign v_wready  = w_active;
  assign v_bvalid  = b_valid;
  assign v_bid     = 4'h0;
  assign v_bresp   = 2'b00;

  always @(posedge clk) begin
    if (v_awvalid && v_awready) begin
      w_active <= 1'b1;
      w_addr   <= v_awaddr;
      w_bytes  <= 9'd1 << v_awsize;
    end
    if (w_active && v_wvalid && v_wready) begin
      // 按 beat 对齐 + 字节通道写：WSTRB 位位置即 beat 内字节通道（AXI4 窄传输规则）
      wr_base = (w_addr[25:5] << 5);
      for (int i = 0; i < 32; i++)
        if (v_wstrb[i]) mem[wr_base + i] <= v_wdata[i*8 +: 8];
      w_addr <= w_addr + 64'(w_bytes);
      if (v_wlast) begin
        w_active <= 1'b0;
        b_valid  <= 1'b1;
      end
    end
    if (b_valid && v_bready) b_valid <= 1'b0;
  end

  // ================================================================ 任务
  task automatic axi_lite_write(input [11:0] addr, input [31:0] data);
    int guard;
    begin
      @(posedge clk);
      s_awaddr <= addr; s_awvalid <= 1'b1;
      s_wdata  <= data; s_wvalid  <= 1'b1;
      guard = 0;
      while (!(s_awready && s_wready) && (guard < 1000)) begin @(posedge clk); guard++; end
      if (guard >= 1000) $display("[tb] WARN: axi_lite_write handshake timeout @%h", addr);
      @(posedge clk);
      s_awvalid <= 1'b0; s_wvalid <= 1'b0;
      guard = 0;
      while (!s_bvalid && (guard < 1000)) begin @(posedge clk); guard++; end
      if (guard >= 1000) $display("[tb] WARN: axi_lite_write bvalid timeout @%h", addr);
      @(posedge clk);
    end
  endtask

  task automatic axi_lite_read(input [11:0] addr, output [31:0] data);
    int guard;
    begin
      @(posedge clk);
      s_araddr <= addr; s_arvalid <= 1'b1;
      guard = 0;
      while (!s_arready && (guard < 1000)) begin @(posedge clk); guard++; end
      if (guard >= 1000) $display("[tb] WARN: axi_lite_read ar timeout @%h", addr);
      @(posedge clk);
      s_arvalid <= 1'b0;
      guard = 0;
      while (!s_rvalid && (guard < 1000)) begin @(posedge clk); guard++; end
      if (guard >= 1000) $display("[tb] WARN: axi_lite_read rvalid timeout @%h", addr);
      data = s_rdata;
      @(posedge clk);
    end
  endtask

  // 读记录中的时间戳（16B 记录，t @ offset 8，小端 u64）
  function automatic [63:0] rec_t(input int idx);
    int base;
    logic [63:0] t;
    begin
      base = idx*16 + 8;
      t = 64'h0;
      for (int b = 0; b < 8; b++) t[b*8 +: 8] = mem[base + b];
      return t;
    end
  endfunction

  // 与 golden 文件逐字节比对：分块读 + 即时比对（不整块缓存——xsim 仿真内存紧张）
  logic [7:0] io_chunk [0:4095];          // 分块读缓冲（兼容 xsim 的 $fread；兼作比对缓冲）
  int         g_mism = 0;                      // 累计不一致字节（供最终判定）
  task automatic compare_file(input string path, input [63:0] addr,
                              input int nbytes, input string tag);
    int fd, nread, mism, i;
    int unsigned a;
    begin
      fd = $fopen(path, "rb");
      if (fd == 0) begin
        $display("[cmp] %-12s cannot open %s (skipped)", tag, path);
        return;
      end
      nread = 0;
      mism  = 0;
      a     = addr[25:0];
      while (nread < nbytes) begin
        int got, blk;
        got = $fread(io_chunk, fd);
        if (got <= 0) break;
        blk = got;
        if (nread + blk > nbytes) blk = nbytes - nread;
        for (i = 0; i < blk; i++) begin
          if (mem[a + nread + i] !== io_chunk[i]) begin
            if (mism < 8)
              $display("[cmp] %-12s diff @%0d: exp=%02x got=%02x",
                       tag, nread + i, io_chunk[i], mem[a + nread + i]);
            mism++;
          end
        end
        nread += got;
      end
      $fclose(fd);
      if (nread < nbytes)
        $display("[cmp] %-12s file shorter than expected: %0d < %0d", tag, nread, nbytes);
      g_mism += mism;
      if (mism == 0 && nread >= nbytes)
        $display("[cmp] %-12s byte-exact PASS (%0d B)", tag, nread);
      else
        $display("[cmp] %-12s MISMATCH %0d / %0d bytes", tag, mism, nread);
    end
  endtask

  // ================================================================ 主流程
  string       golden_dir = "out_golden_small";
  int          max_cycles = 5_000_000;
  int          fd, n, nrec, i;
  logic [31:0] rd;
  logic [63:0] tmin;

  initial begin
    string ldr_frame = "0000";
    int    wd_cycles = 0;                    // 看门狗阈值（0 = 禁用）
    int    pp_check  = 0;                    // 1 = 追加第二窗验证 ping-pong 双 scratch
    void'($value$plusargs("GOLDEN_DIR=%s", golden_dir));
    void'($value$plusargs("MAX_CYCLES=%d", max_cycles));
    void'($value$plusargs("LDR_FRAME=%s", ldr_frame));
    void'($value$plusargs("WD_CYCLES=%d", wd_cycles));
    $display("=== tb_efhi_preprocess ===  golden=%s  max_cycles=%0d  ldr_frame=%s",
             golden_dir, max_cycles, ldr_frame);

    // 等待复位释放（否则首次寄存器写落在复位期内，bvalid 不会返回）
    wait (reset_n === 1'b1);
    $display("[tb] reset released @%0t", $time);

    // ---- 1) 事件记录 -> DDR 模型
    fd = $fopen({golden_dir, "/events_event2d.bin"}, "rb");
    if (fd == 0) begin
      $display("[tb] ERROR: %s/events_event2d.bin not found (run model/gen_golden.py first)", golden_dir);
      $finish;
    end
    // 分块读取：先读入 4KB 小数组再拷入 mem。xsim 对大数组的 $fread(..., start) 行为
    // 不可靠（实测 "Start address out of bounds" 且只读 32B），小数组分块在两种仿真器下都稳定。
    n = 0;
    while (n < MEM_BYTES) begin
      int got;
      got = $fread(io_chunk, fd);
      if (got <= 0) break;
      for (int k = 0; k < got; k++) mem[n + k] = io_chunk[k];
      n += got;
    end
    $fclose(fd);
    nrec = n / 16;
    $display("[tb] events loaded: %0d bytes (%0d records) @%0t", n, nrec, $time);

    // ---- 1b) APS 帧 -> DDR 模型（LDR 通路输入；缺失则 LDR 读全 0）
    fd = $fopen($sformatf("%s/aps_frame_%s.bin", golden_dir, ldr_frame), "rb");
    if (fd != 0) begin
      n = 0;
      while ((APS_BASE[25:0] + n) < MEM_BYTES) begin
        int got;
        got = $fread(io_chunk, fd);
        if (got <= 0) break;
        for (int k = 0; k < got; k++) mem[APS_BASE[25:0] + n + k] = io_chunk[k];
        n += got;
      end
      $fclose(fd);
      $display("[tb] APS frame loaded: %0d bytes @%h", n, APS_BASE);
    end else begin
      $display("[tb] APS frame not found (LDR input stays zero)");
    end

    // ---- 2) t0 = min(t)（与 gen_golden.py 一致）
    tmin = rec_t(0);
    for (i = 1; i < nrec; i++) if (rec_t(i) < tmin) tmin = rec_t(i);
    $display("[tb] t0 = %0d us @%0t", tmin, $time);

    // ---- 3) 配置（单引擎串行模式先跑通）
    axi_lite_write(`REG_WINDOW_ID,        32'h1);
    axi_lite_write(`REG_WINDOW_END_LO,  tmin[31:0]);
    axi_lite_write(`REG_WINDOW_END_HI,  tmin[63:32]);
    axi_lite_write(`REG_WINDOW_US,        32'd10000);
    axi_lite_write(`REG_EVT_ADDR_LO,      EVT_BASE[31:0]);
    axi_lite_write(`REG_EVT_ADDR_HI,      EVT_BASE[63:32]);
    axi_lite_write(`REG_REC_COUNT,        32'(nrec));
    axi_lite_write(`REG_SKEW_US,          32'h0);
    axi_lite_write(`REG_EVENT_OUT_ADDR_LO, EVENT_OUT_BASE[31:0]);
    axi_lite_write(`REG_EVENT_OUT_ADDR_HI, EVENT_OUT_BASE[63:32]);
    axi_lite_write(`REG_LDR_OUT_ADDR_LO,  LDR_OUT_BASE[31:0]);
    axi_lite_write(`REG_LDR_OUT_ADDR_HI,  LDR_OUT_BASE[63:32]);
    axi_lite_write(`REG_SCRATCH_A_LO,     SCRATCH_A_BASE[31:0]);
    axi_lite_write(`REG_SCRATCH_A_HI,     SCRATCH_A_BASE[63:32]);
    axi_lite_write(`REG_SCRATCH_B_LO,     SCRATCH_B_BASE[31:0]);
    axi_lite_write(`REG_SCRATCH_B_HI,     SCRATCH_B_BASE[63:32]);
    axi_lite_write(`REG_APS_ADDR_LO,      APS_BASE[31:0]);
    axi_lite_write(`REG_APS_ADDR_HI,      APS_BASE[63:32]);
    axi_lite_write(`REG_ROI_XY,           32'h003C_00F0);   // y0=60, x0=240
    axi_lite_write(`REG_NUM_ENGINES,      32'd4);           // 4 引擎（区带分片并行）
    axi_lite_write(`REG_WATCHDOG_CYCLES,  wd_cycles);       // 看门狗阈值（0 = 禁用）
    $display("[tb] WD_CYCLES = %0d", wd_cycles);
`ifdef TB_TINY
    axi_lite_write(`REG_FLAGS,            32'h02);          // tiny 模式：仅 bit5 INPUT_BGR（不跑 LDR）
`else
    axi_lite_write(`REG_FLAGS,            32'h22);          // bit1 LDR_ENABLE + bit5 INPUT_BGR；tie_even
`endif

    // ---- 4) ABI 校验
    axi_lite_read(`REG_ID, rd);
    if (rd !== `EFHI_ABI) begin
      $display("[tb] ERROR: ABI mismatch: %h", rd);
      $finish;
    end
    $display("[tb] ABI OK: %h", rd);

    // ---- 5) START（bit0=START, bit2=IRQ_EN）
    axi_lite_write(`REG_CTRL, 32'h5);
    $display("[tb] START issued @%0t  (phase: event read + accumulate)", $time);

    // （吞吐基线打点在模块级 always 中完成，见文件顶部 perf_c* 变量）

    fork
      begin : wait_done
        wait (irq === 1'b1);
        $display("[tb] done irq @%0t  (phase: scan/quantize/writeback done)", $time);
      end
      begin : timeout
        repeat (max_cycles) @(posedge clk);
        $display("[tb] ERROR: timeout (%0d cycles)", max_cycles);
        $display("[tb] probe: ev_rd_req=%b mux_arvalid=%b mux_st=%0d evt_state=%0d beat_cnt=%0d accepted=%0d",
                 dut.ev_rd_req, dut.m_axi_arvalid, dut.u_axi_mux.st, dut.u_evt_reader.state,
                 dut.u_evt_reader.beat_cnt, dut.accepted);
        $display("[tb] probe2: tstate=%0d ev_done_w=%b | eng0 busy=%b req=%b gnt=%b rdone=%b wrdone=%b cnt=%0d | pend_v=%b pend_eng=%0d sc_gnt=%b acc_done=%b scan_busy=%b qdone=%b",
                 dut.tstate, dut.ev_done_w,
                 dut.g_eng[0].u_eng.busy_q, dut.g_eng[0].u_eng.rmw_req, dut.eng_rmw_gnt[0],
                 dut.eng_rmw_done[0], dut.eng_wr_done[0], dut.g_eng[0].u_eng.acc_counted,
                 dut.pend_v, dut.pend_eng, dut.sc_gnt, dut.acc_done, dut.quant_busy, dut.quant_done_p);
        $display("[tb] probe3: ev_ready=%b q_lane_valid=%b ev_valid=%b rd_ready=%b buf_v=%b out_phase=%b in_win=%b in_roi=%b | mux kind=%0d rem=%0d rd_active=%b rready=%b",
                 dut.ev_ready, dut.q_lane_valid, dut.ev_valid, dut.ev_rd_ready,
                 dut.u_evt_reader.beat_buf_v, dut.u_evt_reader.out_phase,
                 dut.u_evt_reader.in_win, dut.u_evt_reader.in_roi,
                 dut.u_axi_mux.rd_kind_q, dut.u_axi_mux.rd_rem_q, dut.u_axi_mux.rd_active, dut.m_axi_rready);
        $display("[tb] probe4: r_active=%b ar_hs_q=%b r_cnt=%0d r_addr=%h | arvalid=%b arready=%b rvalid=%b rready=%b rlast=%b",
                 r_active, ar_hs_q, r_cnt, r_addr, m_arvalid, m_arready, m_rvalid, m_rready, m_rlast);
        $display("[tb] probe5: ldr state=%0d row=%0d rbeat=%0d wbeat=%0d rd_hold=%b wr_req=%b | ar_cnt=%0d beat_cnt_tb=%0d",
                 dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.wbeat,
                 dut.u_ldr.rd_hold, dut.u_ldr.wr_req, ar_cnt, beat_cnt_tb);
        $display("[tb] probe6: recent AR addrs: %h %h %h %h",
                 ar_h_addr[0], ar_h_addr[1], ar_h_addr[2], ar_h_addr[3]);
        $display("[tb] probe7: abs state=%0d req_hold=%b rd_pending=%b wr_pending=%b rd_cnt=%0d | mux rd_addr_q=%h",
                 dut.u_absmax_quant.state, dut.u_absmax_quant.req_hold, dut.u_absmax_quant.rd_pending,
                 dut.u_absmax_quant.wr_pending, dut.u_absmax_quant.rd_cnt, dut.u_axi_mux.rd_addr_q);
        $finish;
      end
    join_any
    disable fork;

    // ---- 6) 状态回读
    axi_lite_read(`REG_ERROR_CODE, rd);      $display("[tb] ERROR_CODE = %0d", rd);
    axi_lite_read(`REG_ACCEPTED,   rd);      $display("[tb] ACCEPTED   = %0d", rd);
    axi_lite_read(`REG_DROPPED,    rd);      $display("[tb] DROPPED    = %0d", rd);
    axi_lite_read(`REG_DROP_ROI,   rd);      $display("[tb] DROP_ROI   = %0d", rd);
    axi_lite_read(`REG_ABSMAX,     rd);      $display("[tb] ABSMAX     = %0d", rd);
    axi_lite_read(`REG_STATUS,     rd);      $display("[tb] STATUS     = %h", rd);
    axi_lite_read(`REG_COMPLETED_WINDOW, rd); $display("[tb] COMPLETED_WINDOW = %0d", rd);
    $display("[tb] probe8: wd_expired=%b wd_timeout=%b watchdog_cycles=%0d tstate=%0d",
             dut.wd_expired, dut.wd_timeout, dut.watchdog_cycles, dut.tstate);
    // 注：调试期的大量内部探针（引擎/仲裁/读链路/scratch 内容统计）已随 M1 收尾移除；
    //     排查问题时可在超时分支（上方 timeout 块）的探针基础上临时恢复。

    void'($value$plusargs("PINGPONG_CHECK=%d", pp_check));

    // ---- 6b) ping-pong 验证（+PINGPONG_CHECK=1）：同配置重跑第二窗 -> 结果应写入 scratch B
    if (pp_check) begin
      $display("[tb] pingpong: window2 START (expect scratch B) @%0t", $time);
      axi_lite_write(`REG_IRQ_STATUS, 32'h7);            // 清中断（W1C）
      axi_lite_write(`REG_CTRL,       32'h5);            // 同配置再 START（pingpong 已翻转 -> B 面）
      fork
        begin wait (irq === 1'b1); $display("[tb] pingpong: window2 irq @%0t", $time); end
        begin
          repeat (max_cycles) @(posedge clk);
          $display("[tb] ERROR: pingpong window2 timeout (%0d cycles)", max_cycles);
        end
      join_any
      disable fork;
      compare_file({golden_dir, "/voxel_q12_hwc.bin"}, SCRATCH_B_BASE, 9_600_000, "voxel_q12_B");
    end

    // ---- 6c) 吞吐基线汇总（阶段 cycle 与等效带宽）
    $display("[perf] phase cycles @100MHz: evt=%0d scan=%0d ldr=%0d total=%0d",
             perf_c_scan - perf_c_evt, perf_c_ldr - perf_c_scan, perf_c_done - perf_c_ldr,
             perf_c_done - perf_c_evt);
    $display("[perf] event : %0.3f cycle/evt -> %0.2f MEPS @100MHz (accepted=%0d)",
             real'(perf_c_scan - perf_c_evt) / real'(dut.accepted),
             100.0 * real'(dut.accepted) / real'(perf_c_scan - perf_c_evt), dut.accepted);
    $display("[perf] scanBW: rd 9.6MB + wr 2.4MB in %0d cyc -> %0.2f GB/s (read-only %0.2f)",
             perf_c_ldr - perf_c_scan,
             (12.0 * 1024.0 * 1024.0) / (real'(perf_c_ldr - perf_c_scan) * 10.0),
             (9.6 * 1024.0 * 1024.0) / (real'(perf_c_ldr - perf_c_scan) * 10.0));
    $display("[perf] ldrBW : rd 2.76MB + wr 1.44MB in %0d cyc -> %0.2f GB/s",
             perf_c_done - perf_c_ldr, (4.2 * 1024.0 * 1024.0) / (real'(perf_c_done - perf_c_ldr) * 10.0));

    // ---- 7) 分层逐字节比对（中间级 Q12 体素 -> 最终 int8）
    compare_file({golden_dir, "/voxel_q12_hwc.bin"},  SCRATCH_A_BASE, 9_600_000, "voxel_q12");
    compare_file({golden_dir, "/event_int8_hwc.bin"}, EVENT_OUT_BASE, 2_400_000, "event_int8");
`ifndef TB_TINY
    compare_file($sformatf("%s/ldr_golden_%s.bin", golden_dir, ldr_frame), LDR_OUT_BASE, 1_440_000, "ldr_u8");
`else
    $display("[cmp] ldr_u8       skipped (TB_TINY mode, LDR disabled)");
`endif

    // ---- 8) 判定
    if (g_mism == 0) $display("==> E2E COMPARE: PASS @%0t", $time);
    else             $display("==> E2E COMPARE: FAIL (%0d bytes differ) @%0t", g_mism, $time);

    $finish;
  end

endmodule

