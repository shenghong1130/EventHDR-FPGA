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

module tb_efhi_preprocess;

  // ---------------------------------------------------------------- 时钟/复位
  logic clk = 1'b0;
  logic reset_n = 1'b0;
  always #5 clk = ~clk;                        // 100 MHz
  initial begin
    reset_n = 1'b0;
    repeat (20) @(posedge clk);
    reset_n = 1'b1;
  end

  // ---------------------------------------------------------------- 波形导出（+DUMP）
  //   $dumpvars 是标准系统任务（不依赖仿真器的 vcd 命令）；只 dump DUT 层次，
  //   避免把 TB 的 32 MB DDR 数组中写进波形。
  //   +DUMP_SKIP_US / +DUMP_US 控制窗口（1 us = 100 拍 @100 MHz）。
  int dump_skip_us = 0, dump_us = 20;
  initial begin
    if ($test$plusargs("DUMP")) begin
      void'($value$plusargs("DUMP_SKIP_US=%d", dump_skip_us));
      void'($value$plusargs("DUMP_US=%d", dump_us));
      repeat (dump_skip_us * 100) @(posedge clk);
      $dumpfile($sformatf("wave_%0dus.vcd", dump_skip_us));
      $dumpvars(0, tb_efhi_preprocess.dut);
      repeat (dump_us * 100) @(posedge clk);
      $dumpoff;
      $display("[tb] waveform dumped: wave_%0dus.vcd  (%0d~%0d us)",
               dump_skip_us, dump_skip_us, dump_skip_us + dump_us);
    end
  end

  // ---------------------------------------------------------------- 吞吐基线打点
  //   模块级 always（不受 initial 内 disable fork 影响）；记录各阶段首个进入拍的自由运行 cycle 数。
  int perf_c = 0, perf_c_evt = 0, perf_c_scan = 0, perf_c_ldr = 0, perf_c_done = 0;
  // ★ 2026-10-22：AXI 读侧"按类目"计数探针（纯 TB，不改 RTL）
  //   板上现象：event 输出整体后移 512 B = 多消费 64 拍 ⇒ 需要知道谁多发了 AR / 谁多收了拍
  int unsigned tb_ar_n   = 0;
  int unsigned tb_b_scan = 0;
  int unsigned tb_b_ev   = 0;
  int unsigned tb_b_aps  = 0;
  int unsigned tb_ar_ev = 0, tb_ar_scan = 0, tb_ar_aps = 0;
  int unsigned tb_beats_bad = 0;   // ARLEN+1 与 ifq 条目 beats 不一致的次数
  int unsigned tb_beats_hi  = 0;   // 条目 beats > ARLEN+1（会多收拍）
  int unsigned tb_beats_lo  = 0;   // 条目 beats < ARLEN+1（会少收拍）
  int unsigned tb_ar_beyond = 0;
  // S_SCAN 尾部三笔段的历史（地址低 32 位 + 拍数）
  logic        tb_start_seen   = 1'b0;
  int unsigned tb_scan_entries = 0;   // 进入 S_SCAN 的次数（应 1）
  int unsigned tb_start_n      = 0;   // start 脉冲次数（应 1）
  int unsigned tb_quant_entries= 0;   // 进入 S_QUANT 的次数（应 1）
  logic [2:0]  tb_st_d = 3'd0;
  logic [31:0] tb_h_a0 = 0, tb_h_a1 = 0, tb_h_a2 = 0;
  int unsigned tb_h_l0 = 0, tb_h_l1 = 0, tb_h_l2 = 0;
  int unsigned tb_same_burst = 0;   // 连续两笔 {addr,arlen} 完全相同
  logic [63:0] tb_pa = 0; logic [7:0] tb_pl = 0; logic tb_pv = 0;
  int unsigned tb_rem_max = 0;   // SCAN AR 处观察到的最大 (rd_rem_q + 本段拍数) = 装载的请求拍数
  int unsigned tb_rem_first = 0; // 每遍首段时的装载值（首个样本）
  int unsigned tb_seg_scan_n  = 0, tb_seg_scan_bt  = 0;   // S_SCAN 期间的段数/拍数
  int unsigned tb_seg_quant_n = 0, tb_seg_quant_bt = 0;   // S_QUANT 期间的段数/拍数
  int unsigned tb_seg_over_n  = 0, tb_seg_over_bt  = 0;   // 其余阶段（S_BROAD/S_RECIP等）
  int unsigned tb_over_seg  = 0;   // 段拍数 > 当时剩余拍数（收口失败）
  int unsigned tb_over_seg0 = 0;   // 首个超发的段拍数
  int unsigned tb_over_rem0 = 0;   // 该段发出时的 rd_rem_q
  int unsigned tb_seg_n     = 0;   // SCAN 段总数
  int unsigned tb_seg_sum   = 0;   // 段拍数总和（应 = 600000）
  int unsigned tb_end_over  = 0;   // 结束地址越过 scratch 末尾的 AR 数
  int unsigned tb_end_over_bt = 0; // 越界拍数合计
  int unsigned tb_max_off   = 0;   // SCAN AR 相对 scratch 基址的最远字节偏移
  int unsigned tb_over_off  = 0;   // 首个越界 AR 的偏移（诊断用）   // SCAN AR 地址越过 scratch 末尾
  int unsigned tb_ar_dup    = 0;   // SCAN AR 与上一笔同地址（重复受理）
  int unsigned tb_ar_off    = 0;   // SCAN AR 地址不在 32B 网格上
  logic [63:0] tb_last_ar_addr = 64'h0;
  logic        tb_last_ar_v    = 1'b0;
  int unsigned tb_seq_bad  = 0;    // SCAN AR 地址未按顺序推进（重读/跳读）
  int unsigned tb_dbg_rem = 0, tb_dbg_act = 0, tb_dbg_ifq = 0, tb_dbg_len = 0, tb_dbg_st = 0;
  int unsigned tb_dbg_kind = 0, tb_dbg_rdst = 0;
  int unsigned tb_seq_bad0 = 0;    // 第一个错序样本的低位地址
  int unsigned tb_seq_exp0 = 0;    // 期望地址（低位）
  logic [63:0] tb_exp_addr = 64'h0;
  int unsigned tb_push_scan = 0;    // 以 K_SCAN 推出的 ifq 条目数（期望 18,750）
  int unsigned tb_push_beats = 0;   // 这些条目声明的拍数总和（期望 600,000）
  int unsigned tb_scan_stall = 0;  // scan 通道被反压的周期数（旧探针多计的量）
  int unsigned tb_b_quant   = 0;   // 量化遍(S_QUANT)期间收到的拍数，期望 300000
  int unsigned tb_b_scanall = 0;
  int unsigned tb_req_scan  = 0;   // ABS 发出的 SCAN 请求数（scan_rd_req 上升沿）
  int unsigned tb_arlen_sum = 0;   // 所有 AR 的 (arlen+1) 之和 = 从机应发出的总拍数
  int unsigned tb_ar_full   = 0;   // arlen==31（整 32 拍）
  int unsigned tb_ar_short  = 0;   // arlen<31（被 4KB 切段）
  reg          tb_req_d     = 0;
  always @(posedge dut.clk) begin
    if (dut.m_axi_ev_arvalid && dut.m_axi_ev_arready) begin
      tb_ar_n <= tb_ar_n + 1;
      case (dut.u_axi_mux.rd_kind_q)
        3'd0: tb_ar_ev   <= tb_ar_ev + 1;   // K_EV
        3'd1: tb_ar_scan <= tb_ar_scan + 1; // K_SCAN
        3'd2: tb_ar_aps  <= tb_ar_aps + 1;  // K_APS
        default: ;
      endcase
    end
    // ★ 2026-10-22 修正：只数【被接受】的拍（valid && rready）。
    //   原探针漏了 rready ⇒ 反压时同一拍在总线上保持多拍会被重复计数。
    if (dut.scan_rd_valid && dut.m_axi_ev_rready) begin
      tb_b_scan <= tb_b_scan + 1;
      if (dut.u_absmax_quant.state == 3'd3) tb_b_quant <= tb_b_quant + 1;
    end
    if (dut.scan_rd_valid && !dut.m_axi_ev_rready) tb_scan_stall <= tb_scan_stall + 1;
    if (dut.ev_rd_valid   && dut.ev_rd_ready)   tb_b_ev   <= tb_b_ev + 1;
    if (dut.aps_rd_valid)  tb_b_aps  <= tb_b_aps + 1;
    tb_req_d <= dut.scan_rd_req;
    // ★ 状态机进入次数：S_IDLE=0 S_SCAN=1 S_QUANT=3
    tb_st_d <= dut.u_absmax_quant.state;
    if (dut.u_absmax_quant.state != tb_st_d) begin
      if (dut.u_absmax_quant.state == 3'd1) tb_scan_entries  <= tb_scan_entries + 1;
      if (dut.u_absmax_quant.state == 3'd3) tb_quant_entries <= tb_quant_entries + 1;
    end
    if (dut.u_absmax_quant.start && (dut.u_absmax_quant.state == 3'd0)) begin
      if (!tb_start_seen) tb_start_n <= tb_start_n + 1;
      tb_start_seen <= 1'b1;
    end else if (!dut.u_absmax_quant.start) tb_start_seen <= 1'b0;
    if (dut.scan_rd_req && !tb_req_d) tb_req_scan <= tb_req_scan + 1;
    if (dut.m_axi_ev_arvalid && dut.m_axi_ev_arready) begin
      // ★ SCAN 类 AR 的三个审计量（判断"多出的突发"是什么形态）
      // ★ 2026-10-22：ARLEN+1 与 ifq 条目 beats 必须相等（否则计数会多/少拍）
      if ((32'(dut.m_axi_ev_arlen) + 32'd1) != 32'(dut.u_axi_mux.ifq_beats[dut.u_axi_mux.ifq_wp])) begin
        tb_beats_bad <= tb_beats_bad + 1;
        if (32'(dut.u_axi_mux.ifq_beats[dut.u_axi_mux.ifq_wp]) > (32'(dut.m_axi_ev_arlen) + 32'd1))
          tb_beats_hi <= tb_beats_hi + 1;
        else
          tb_beats_lo <= tb_beats_lo + 1;
      end
      // ★ 2026-10-22：SCAN 的 AR 地址必须严格按顺序推进（base + 已读拍数*32）。
      //   错序 = 重读或跳读 ⇒ 这才是"多读 64 拍"的可能形态（相邻重复/越界都查不到）。
      if (!dut.u_axi_mux.sc_rd_active && (dut.u_axi_mux.rd_kind_q == 3'd1)) begin
        // ★ 本段拍数是否超过"当时的剩余拍数"（rd_rem_q 在此拍尚未被扣减）
        tb_seg_n   <= tb_seg_n + 1;
        // 同笔 burst 重发检测
        if (tb_pv && (dut.m_axi_ev_araddr == tb_pa) && (dut.m_axi_ev_arlen == tb_pl))
          tb_same_burst <= tb_same_burst + 1;
        tb_pa <= dut.m_axi_ev_araddr; tb_pl <= dut.m_axi_ev_arlen; tb_pv <= 1'b1;
        // S_SCAN 尾部历史
        if (dut.u_absmax_quant.state == 3'd1) begin
          tb_h_a2 <= tb_h_a1; tb_h_l2 <= tb_h_l1;
          tb_h_a1 <= tb_h_a0; tb_h_l1 <= tb_h_l0;
          tb_h_a0 <= dut.m_axi_ev_araddr[31:0]; tb_h_l0 <= 32'(dut.m_axi_ev_arlen) + 32'd1;
        end
        if ((dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_ev_arlen) + 32'd1) > 32'(tb_rem_max))
          tb_rem_max <= dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_ev_arlen) + 32'd1;
        if ((tb_rem_first == 0) && ((dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_ev_arlen) + 32'd1) > 32'd1000))
          tb_rem_first <= dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_ev_arlen) + 32'd1;
        // ★ 按 ABS 所处阶段分账：S_SCAN=1, S_QUANT=3，其余归入 over
        case (dut.u_absmax_quant.state)
          3'd1: begin tb_seg_scan_n  <= tb_seg_scan_n  + 1; tb_seg_scan_bt  <= tb_seg_scan_bt  + 32'(dut.m_axi_ev_arlen) + 32'd1; end
          3'd3: begin tb_seg_quant_n <= tb_seg_quant_n + 1; tb_seg_quant_bt <= tb_seg_quant_bt + 32'(dut.m_axi_ev_arlen) + 32'd1; end
          default: begin tb_seg_over_n <= tb_seg_over_n + 1; tb_seg_over_bt <= tb_seg_over_bt + 32'(dut.m_axi_ev_arlen) + 32'd1; end
        endcase
        tb_seg_sum <= tb_seg_sum + 32'(dut.m_axi_ev_arlen) + 32'd1;
        if ((32'(dut.m_axi_ev_arlen) + 32'd1) > dut.u_axi_mux.rd_rem_q) begin
          tb_over_seg <= tb_over_seg + 1;
          if (tb_over_seg == 0) begin
            tb_over_seg0 <= 32'(dut.m_axi_ev_arlen) + 32'd1;
            tb_over_rem0 <= dut.u_axi_mux.rd_rem_q;
          end
        end
        if ((tb_exp_addr != 64'h0) && (dut.m_axi_ev_araddr != tb_exp_addr)) begin
          tb_seq_bad <= tb_seq_bad + 1;
          if (tb_seq_bad == 0) begin
            tb_seq_bad0 <= dut.m_axi_ev_araddr[31:0];
            tb_seq_exp0 <= tb_exp_addr[31:0];
            tb_dbg_rem  <= dut.u_axi_mux.rd_rem_q;
            tb_dbg_act  <= {31'd0, dut.u_axi_mux.rd_active};
            tb_dbg_ifq  <= dut.u_axi_mux.ifq_cnt;
            tb_dbg_len  <= 32'(dut.m_axi_ev_arlen);
            tb_dbg_st   <= {29'd0, dut.u_axi_mux.rd_st};
            tb_dbg_kind <= {29'd0, dut.u_axi_mux.rd_kind_q};
          end
        end
        tb_exp_addr <= dut.m_axi_ev_araddr + ((64'(dut.m_axi_ev_arlen) + 64'd1) << 5);
      end
      // ★ 推入侧口径：AR 握手即推一条 ifq 条目，kind = sc_rd_active ? K_SC : rd_kind_q
      if (!dut.u_axi_mux.sc_rd_active && (dut.u_axi_mux.rd_kind_q == 3'd1)) begin
        tb_push_scan  <= tb_push_scan + 1;
        tb_push_beats <= tb_push_beats + 32'(dut.m_axi_ev_arlen) + 32'd1;
      end
      if (dut.u_axi_mux.rd_kind_q == 3'd1) begin
        // ★ 用【真实基址】dut.scratch_cur（仿真里 scratch A = 0x00B0_0000，不是我早先假设的 0x0500_0000）
        if (dut.m_axi_ev_araddr >= (dut.scratch_cur + 64'd9_600_000)) tb_ar_beyond <= tb_ar_beyond + 1;
        // ★ 结束地址越界（起始在界内、长度超出去）——这才是 +128 拍的唯一剩余形态
        if ((dut.m_axi_ev_araddr + ((64'(dut.m_axi_ev_arlen) + 64'd1) << 5)) > (dut.scratch_cur + 64'd9_600_000)) begin
          tb_end_over    <= tb_end_over + 1;
          tb_end_over_bt <= tb_end_over_bt + ((dut.m_axi_ev_araddr + ((64'(dut.m_axi_ev_arlen) + 64'd1) << 5))
                                              - (dut.scratch_cur + 64'd9_600_000)) / 32;
        end
        if ((dut.m_axi_ev_araddr - dut.scratch_cur) > 64'(tb_max_off))
          tb_max_off <= dut.m_axi_ev_araddr - dut.scratch_cur[31:0];
        if ((dut.m_axi_ev_araddr >= (dut.scratch_cur + 64'd9_600_000)) && (tb_ar_beyond == 0))
          tb_over_off <= dut.m_axi_ev_araddr - dut.scratch_cur[31:0];
        if ((dut.m_axi_ev_araddr & 64'h1F) != 64'd0)                    tb_ar_off    <= tb_ar_off + 1;
        if (tb_last_ar_v && (dut.m_axi_ev_araddr == tb_last_ar_addr))  tb_ar_dup    <= tb_ar_dup + 1;
        tb_last_ar_addr <= dut.m_axi_ev_araddr;
        tb_last_ar_v    <= 1'b1;
      end
      tb_arlen_sum <= tb_arlen_sum + 32'(dut.m_axi_ev_arlen) + 32'd1;
      if (dut.m_axi_ev_arlen == 8'd31) tb_ar_full  <= tb_ar_full + 1;
      else                          tb_ar_short <= tb_ar_short + 1;
    end
  end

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
`elsif TB_APS4K
  // 4K 端到端（v2）：APS 8~33MB（独占）· scratch 33~53MB · 输出 53~58MB ⇒ 60MB
  //   ⚠ TB 用 [25:0] 索引内存 ⇒ 所有地址必须 < 64MB ✓
  localparam int MEM_BYTES = 60*1024*1024;
`else
  localparam int MEM_BYTES = 32*1024*1024;    // 双 scratch：A@11MB + B@21MB，各 9.6MB -> 30.6MB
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
`ifdef TB_APS4K
  // 4K 端到端（v2，全帧事件口径）：五段必须**互不重叠** ✗（全部 < 64MB，TB 用 [25:0] 索引 ✓）
  //   EVT(全帧 10.5MB)@0 · APS(24.88MB)@11MB · SCRATCH_A@36 · SCRATCH_B@46 · 输出@56/58.5 ⇒ 60MB
  //   ⚠ 历史坑：APS 曾放 8MB ⇒ 覆盖事件索引 ≥ 524288（8MB/16）的记录 ⇒ 探测读垃圾 → seek 收敛到错处 ✗
  localparam [63:0] APS_BASE       = 64'h00B0_0000;   // 11 MB + 24.88 MB -> 35.88 MB
  localparam [63:0] SCRATCH_A_BASE = 64'h0240_0000;   // 36 MB + 9.6 MB -> 45.6 MB
  localparam [63:0] SCRATCH_B_BASE = 64'h02E0_0000;   // 46 MB + 9.6 MB -> 55.6 MB
  localparam [63:0] EVENT_OUT_BASE = 64'h0380_0000;   // 56 MB + 2.4 MB -> 58.4 MB
  localparam [63:0] LDR_OUT_BASE   = 64'h03A8_0000;   // 58.5 MB + 1.44 MB -> 59.94 MB
`else
  localparam [63:0] EVENT_OUT_BASE = 64'h0040_0000;   // 4 MB     + 2.4 MB -> 6.4 MB
  localparam [63:0] LDR_OUT_BASE   = 64'h0068_0000;   // 6.5 MB   + 1.44 MB -> 7.94 MB
  localparam [63:0] APS_BASE       = 64'h0080_0000;   // 8 MB     + 2.76 MB -> 10.76 MB
  // ★§101：native 下 scratch 在 **PL DDR（u_mig_model）**，必须用**独立窗口**，
  //   不能复用 PS DDR 的 0xB00000 —— 那会让"同一数值在 PS 与 PL 指向不同存储"
  //   （计划 §WP5-B 明令禁止的"在 DDR_LOW 里挖洞"）。
  //   ui 模型容量 32 MB ⇒ 窗口取 0x0 起，A=0、B=0x927C00(9.6MB)，合计 19.2MB 在范围内，
  //   且与 PS 侧所有区（APS@64K / OUT@4M、6.5M / SCRA@11M / SCRB@21M）数值上完全不重叠。
  `ifdef NATIVE_SIM
  localparam [63:0] SCRATCH_A_BASE = 64'h0000_0000;   // PL DDR 窗口 A（0）
  localparam [63:0] SCRATCH_B_BASE = 64'h0092_7C00;   // PL DDR 窗口 B（+9.6 MB）
  `else
  localparam [63:0] SCRATCH_A_BASE = 64'h00B0_0000;   // 11 MB    + 9.6 MB -> 20.6 MB
  localparam [63:0] SCRATCH_B_BASE = 64'h0150_0000;   // 21 MB + 9.6 MB -> 30.6 MB（ping-pong 独立 B 面）
  `endif
`endif

`endif
  // ---------------------------------------------------------------- 产写/授权占空比
  logic abs_req_d = 1'b0;
  int unsigned req_cyc = 0, gnt_cyc = 0, both_cyc = 0, req_rise = 0;
  always @(posedge clk) begin
    if (dut.abs_wr_req) req_cyc <= req_cyc + 1;
    if (dut.mux_out_gnt) gnt_cyc <= gnt_cyc + 1;
    if (dut.abs_wr_req && dut.mux_out_gnt) both_cyc <= both_cyc + 1;
    if (dut.abs_wr_req && !abs_req_d) req_rise <= req_rise + 1;
    abs_req_d <= dut.abs_wr_req;
  end

  // ---------------------------------------------------------------- out_owner 队列统计
  int unsigned ow_peak = 0, ow_full_cyc = 0, ow_push = 0, ow_pop = 0;
  always @(posedge clk) begin
    if (dut.mux_out_gnt)  ow_push <= ow_push + 1;
    if (dut.mux_out_done) ow_pop  <= ow_pop  + 1;
    // 占用 = (owp - orp) mod 16
    if (((dut.owp - dut.orp) & 4'hF) > ow_peak) ow_peak <= ((dut.owp - dut.orp) & 4'hF);
    if ((((dut.owp - dut.orp) & 4'hF) >= 4'd15) && dut.out_owner_full) ow_full_cyc <= ow_full_cyc + 1;
  end

  // ---------------------------------------------------------------- mux 写侧统计
  int unsigned mux_aw_n = 0, mux_b_n = 0, wf_peak = 0, wf_full_cyc = 0;
  always @(posedge clk) begin
    if (dut.u_axi_mux.aw_hs) mux_aw_n <= mux_aw_n + 1;
    if (dut.u_axi_mux.b_hs)  mux_b_n  <= mux_b_n  + 1;
    if (dut.u_axi_mux.wr_fifo_cnt > wf_peak) wf_peak <= dut.u_axi_mux.wr_fifo_cnt;
    if (dut.u_axi_mux.wr_fifo_cnt >= 6'd16) wf_full_cyc <= wf_full_cyc + 1;
  end

  // ---------------------------------------------------------------- ABS 写通路统计
  int unsigned abs_wr_n   = 0;      // abs_wr_req && abs_wr_gnt 次数（应为 75000）
  int unsigned abs_ovw_n  = 0;      // 组满时 wr_pending 仍为 1 的次数（覆盖丢写）
  // ★§95：全量校验和 —— 一次覆盖全部 75000 次 voxel 写，区分"内容不同" vs "落盘不同"
  logic [255:0] abs_sum_d = '0;     // 写数据累加和
  logic [255:0] abs_xor_d = '0;     // 写数据异或
  logic [63:0]  abs_sum_a = '0;     // 写地址累加和
  // ★§121：SC 读改写地址探针计数（模块级，供 :352 的 always 块使用）
  int           scd0 = 0, scd1 = 0;
  final begin
    $display("[tb] ABSHASH: n=%0d sum_d=%h xor_d=%h sum_a=%h",
             abs_wr_n, abs_sum_d, abs_xor_d, abs_sum_a);
  end
  always @(posedge clk) begin
    if (dut.abs_wr_req && dut.abs_wr_gnt) begin
      abs_wr_n <= abs_wr_n + 1;
      abs_sum_d <= abs_sum_d + dut.abs_wr_data;
      abs_xor_d <= abs_xor_d ^ dut.abs_wr_data;
      abs_sum_a <= abs_sum_a + dut.abs_wr_addr;
      // ★§94：voxel 写出内容对照（addr/strb/data 是链路最后一个未验证点）
      if (abs_wr_n < 5)
        $display("[tb] ABSWD n=%0d addr=%h strb=%h | d[31:0]=%h d[63:32]=%h d[255:224]=%h",
                 abs_wr_n, dut.abs_wr_addr, dut.abs_wr_strb,
                 dut.abs_wr_data[31:0], dut.abs_wr_data[63:32], dut.abs_wr_data[255:224]);
      // ★§121：SC 读改写地址探针 —— 判定窗1 是"写到 A 面"还是"根本没发"
      //   判据：addr 在 0x927C00 附近 = B 面（对）；在 0x0 附近 = A 面（错）
      if (dut.acc_rmw_req && dut.sc_gnt) begin
        if (dut.pingpong === 1'b0 && scd0 < 3) begin
          $display("[tb] SCADDR win0[%0d] addr=%h cur=%h (A=0 B=%h)",
                   scd0, dut.acc_rmw_addr, dut.scratch_cur, SCRATCH_B_BASE);
          scd0++;
        end else if (dut.pingpong === 1'b1 && scd1 < 3) begin
          $display("[tb] SCADDR win1[%0d] addr=%h cur=%h",
                   scd1, dut.acc_rmw_addr, dut.scratch_cur);
          scd1++;
        end
      end
      // ★§107：定位双窗的 4 个差异字节 —— 打印对应 beat 的 data/strb
      //   差异 beat（窗0）：19074/32873/47214/61563；窗1 的同一 beat = +75000
      if (abs_wr_n == 19074 || abs_wr_n == 32873 || abs_wr_n == 47214 || abs_wr_n == 61563 ||
          abs_wr_n == 94074 || abs_wr_n == 107873 || abs_wr_n == 122214 || abs_wr_n == 136563)
        $display("[tb] ABSPROBE n=%0d addr=%h strb=%h data=%h",
                 abs_wr_n, dut.abs_wr_addr, dut.abs_wr_strb, dut.abs_wr_data);
    end
    // 组满的同一拍上一笔仍未授权（= 覆盖丢写的直接证据）
    if (dut.u_absmax_quant.q_vld && (dut.u_absmax_quant.sub_beat == 3'd3)
        && dut.u_absmax_quant.wr_pending) abs_ovw_n <= abs_ovw_n + 1;
  end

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
  logic [3:0]   m_out_awid;   logic [63:0] m_out_awaddr;  logic [7:0]  m_out_awlen;
  logic [2:0]   m_out_awsize; logic [1:0]  m_out_awburst; logic        m_out_awvalid;
  logic         m_out_awready;
  logic [255:0] m_out_wdata;  logic [31:0] m_out_wstrb;   logic        m_out_wlast, m_out_wvalid;
  logic         m_out_wready;
  logic [3:0]   m_out_bid;    logic [1:0]  m_out_bresp;   logic        m_out_bvalid;
  logic         m_out_bready;
  logic [3:0]   m_ev_arid;   logic [63:0] m_ev_araddr;  logic [7:0]  m_ev_arlen;
  logic [2:0]   m_ev_arsize; logic [1:0]  m_ev_arburst; logic        m_ev_arvalid;
  logic         m_ev_arready;
  logic [3:0]   m_ev_rid;    logic [255:0] m_ev_rdata;  logic [1:0]  m_ev_rresp;
  logic         m_ev_rlast, m_ev_rvalid;
  logic         m_ev_rready;
  // ---- APS 组（第二组只读主口）
  // ★主口（m_axi_*）的读侧信号：与独立的 APS 口（m_axi_aps_*）区分
  logic [3:0]   m_apx_arid;   logic [63:0] m_apx_araddr;  logic [7:0]  m_apx_arlen;
  logic [2:0]   m_apx_arsize; logic [1:0]  m_apx_arburst; logic        m_apx_arvalid;
  logic         m_apx_arready;
  logic [3:0]   m_apx_rid;    logic [255:0] m_apx_rdata;  logic [1:0]  m_apx_rresp;
  logic         m_apx_rlast, m_apx_rvalid;
  logic         m_apx_rready;
  logic [3:0]   m_aps_arid;   logic [63:0] m_aps_araddr;  logic [7:0]  m_aps_arlen;
  logic [2:0]   m_aps_arsize; logic [1:0]  m_aps_arburst; logic        m_aps_arvalid;
  logic         m_aps_arready;
  logic [3:0]   m_aps_rid;    logic [255:0] m_aps_rdata;  logic [1:0]  m_aps_rresp;
  logic         m_aps_rlast, m_aps_rvalid;
  logic         m_aps_rready;
  // ---- 未用 output 侧的落点（output 端口必须接 wire，不能接常量）
  logic [3:0]   dum_ev_awid;   logic [63:0] dum_ev_awaddr; logic [7:0]  dum_ev_awlen;
  logic [2:0]   dum_ev_awsize; logic [1:0]  dum_ev_awburst;logic        dum_ev_awvalid;
  logic [255:0] dum_ev_wdata;  logic [31:0] dum_ev_wstrb;  logic        dum_ev_wlast, dum_ev_wvalid;
  logic [3:0]   dum_ev_bid;    logic [1:0]  dum_ev_bresp;  logic        dum_ev_bvalid;
  logic [3:0]   dum_aps_awid;  logic [63:0] dum_aps_awaddr;logic [7:0]  dum_aps_awlen;
  logic [2:0]   dum_aps_awsize;logic [1:0]  dum_aps_awburst;logic       dum_aps_awvalid;
  logic [255:0] dum_aps_wdata; logic [31:0] dum_aps_wstrb; logic        dum_aps_wlast, dum_aps_wvalid;
  logic [3:0]   dum_aps_bid;   logic [1:0]  dum_aps_bresp; logic        dum_aps_bvalid;
  logic [3:0]   dum_out_arid;  logic [63:0] dum_out_araddr;logic [7:0]  dum_out_arlen;
  logic [2:0]   dum_out_arsize;logic [1:0]  dum_out_arburst;logic       dum_out_arvalid;
  logic [3:0]   dum_out_rid;   logic [255:0] dum_out_rdata;logic [1:0]  dum_out_rresp;
  logic         dum_out_rlast, dum_out_rvalid;
  // bready / rready 是 master 的 output ⇒ 也必须有 wire 落点
  logic         dum_ev_bready, dum_aps_bready, dum_out_rready;

  logic irq;

  // ---------------------------------------------------------------- DUT
  // ================================================================ 架构定案：AXI + UI（唯一通路）
  //   ★2026-10-28 用户指令：**全链路 AXI（SCRATCH_NATIVE=0）已废弃**，
  //     只维护 "AXI(EV/APS/OUT → PS DDR) + UI(SC/SCAN/CLEAR → PL DDR)" 单一路径。
  //   ⇒ SCRATCH_NATIVE **恒为 1**。
  //   `NATIVE_SIM` 宏仍保留 —— 它还控制 u_mig_model 的例化（:1687）与 rd8 的读源
  //   （:774，不定义时会退回读 TB 的 mem[] ⇒ 判据全是假的）。所以**必须永远带它**。
  localparam bit SN = 1'b1;
`ifdef APS_PROBE
  int pl_row=0, pl_bad=0;
  always @(posedge clk) begin
    if (dut.u_ldr.rd_valid && dut.u_ldr.rd_last) begin
      if (pl_row < 12) $display("[LDR-LAST] row=%0d rbeat=%0d state=%0d", dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.state);
      if (dut.u_ldr.rbeat != 11'd1079) pl_bad++;
      pl_row++;
    end
  end
  final begin $display("[LDR-LAST] rows=%0d bad_rbeat=%0d (期望 600 / 0)", pl_row, pl_bad); end
`endif

  // ---- center 口径（+WIN_CENTER 时启用）----
  bit   tb_win_center = 0;
  longint tb_exp_end = 2853339;
  initial begin
    tb_win_center = $test$plusargs("WIN_CENTER");
    void'($value$plusargs("EXP_END=%d", tb_exp_end));
  end
`ifdef APS_PROBE
  int pq_req=0, pq_cmd=0, pq_bytes=0, pq_show=0;
  logic ldr_req_d=0;
  always @(posedge clk) begin
    ldr_req_d <= dut.ldr_rd_req;
    if (dut.ldr_rd_req && !ldr_req_d) begin
      pq_req++;
      pq_bytes += dut.ldr_rd_bytes;
      if (pq_show < 6) begin
        $display("[APSREQ] req#%0d bytes=%0d addr=%h", pq_req, dut.ldr_rd_bytes, dut.ldr_rd_addr);
        pq_show++;
      end
    end
    if (dut.dm_aps_cmd_tvalid && dut.dm_aps_cmd_tready) begin
      pq_cmd++;
      if (pq_cmd <= 6) $display("[DMCMD] #%0d btt=%0d tdata=%h", pq_cmd, dut.dm_aps_cmd_tdata[22:0], dut.dm_aps_cmd_tdata);
    end
  end
  final begin $display("[APSREQ] TOTAL req=%0d bytes=%0d cmd=%0d (4K理论: 600 req / 20,736,000 B)", pq_req, pq_bytes, pq_cmd); end
`endif


`ifndef NATIVE_SIM
`ifndef TB_ALLOW_REAL_DM
  // 忘了带 +define+NATIVE_SIM ⇒ u_mig_model 不例化、rd8 退回 mem[]
  // ⇒ 比对全绿也是假的（§139/§140 就是这么被坑的）。直接 fail-fast。
  initial begin
    $fatal(1, "[TB] 必须带 +define+NATIVE_SIM：本工程只有 AXI+UI 一条通路，全链路 AXI 已废弃");
  end
`endif
`endif
  logic clk_ui = 1'b0;
  always #1.667 clk_ui = ~clk_ui;               // MIG ui_clk = 300 MHz
  logic         ddr_ready_s;
  logic [28:0]  app_addr_s;
  logic [2:0]   app_cmd_s;
  logic         app_en_s, app_rdy_s;
  logic [255:0] app_wdf_data_s, app_rd_data_s;
  logic         app_wdf_wren_s, app_wdf_end_s, app_wdf_rdy_s, app_rd_data_valid_s, app_rd_data_end_s;
  logic [31:0]  app_wdf_mask_s;

  efhi_preprocess_top #(
    .NUM_ENGINES(4), .C_S_AXI_ADDR_WIDTH(12), .SCRATCH_NATIVE(SN),
    .M_AXI_ADDR_WIDTH(64), .M_AXI_DATA_WIDTH(256), .M_AXI_ID_WIDTH(4)
  ) dut (
    .clk(clk), .reset_n(reset_n), .clk_ui(clk_ui), .ddr_ready(ddr_ready_s),
    .app_addr(app_addr_s), .app_cmd(app_cmd_s), .app_en(app_en_s), .app_rdy(app_rdy_s),
    .app_wdf_data(app_wdf_data_s), .app_wdf_wren(app_wdf_wren_s), .app_wdf_end(app_wdf_end_s),
    .app_wdf_mask(app_wdf_mask_s), .app_wdf_rdy(app_wdf_rdy_s),
    .app_rd_data(app_rd_data_s), .app_rd_data_valid(app_rd_data_valid_s), .app_rd_data_end(app_rd_data_end_s),
    .s_axi_awaddr(s_awaddr), .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
    .s_axi_wdata(s_wdata), .s_axi_wstrb(s_wstrb), .s_axi_wvalid(s_wvalid), .s_axi_wready(s_wready),
    .s_axi_bresp(s_bresp), .s_axi_bvalid(s_bvalid), .s_axi_bready(s_bready),
    .s_axi_araddr(s_araddr), .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
    .s_axi_rdata(s_rdata), .s_axi_rresp(s_rresp), .s_axi_rvalid(s_rvalid), .s_axi_rready(s_rready),
    // ---- EV 主口（只读：AR/R 有效；AW/W/B 的 output 接 dummy、input 接常量）
    .m_axi_ev_awid(dum_ev_awid), .m_axi_ev_awaddr(dum_ev_awaddr), .m_axi_ev_awlen(dum_ev_awlen), .m_axi_ev_awsize(dum_ev_awsize),
    .m_axi_ev_awburst(dum_ev_awburst), .m_axi_ev_awvalid(dum_ev_awvalid), .m_axi_ev_awready(1'b0),
    .m_axi_ev_wdata(dum_ev_wdata), .m_axi_ev_wstrb(dum_ev_wstrb), .m_axi_ev_wlast(dum_ev_wlast), .m_axi_ev_wvalid(dum_ev_wvalid),
    .m_axi_ev_wready(1'b0), .m_axi_ev_bid(dum_ev_bid), .m_axi_ev_bresp(dum_ev_bresp), .m_axi_ev_bvalid(1'b0),
    .m_axi_ev_bready(dum_ev_bready),
    .m_axi_ev_arid(m_ev_arid), .m_axi_ev_araddr(m_ev_araddr), .m_axi_ev_arlen(m_ev_arlen), .m_axi_ev_arsize(m_ev_arsize),
    .m_axi_ev_arburst(m_ev_arburst), .m_axi_ev_arvalid(m_ev_arvalid), .m_axi_ev_arready(m_ev_arready),
    .m_axi_ev_rid(m_ev_rid), .m_axi_ev_rdata(m_ev_rdata), .m_axi_ev_rresp(m_ev_rresp), .m_axi_ev_rlast(m_ev_rlast),
    .m_axi_ev_rvalid(m_ev_rvalid), .m_axi_ev_rready(m_ev_rready),
    // ---- APS 主口（只读：由 IP 内 DataMover#2 驱动）
    .m_axi_aps_awid(dum_aps_awid), .m_axi_aps_awaddr(dum_aps_awaddr), .m_axi_aps_awlen(dum_aps_awlen), .m_axi_aps_awsize(dum_aps_awsize),
    .m_axi_aps_awburst(dum_aps_awburst), .m_axi_aps_awvalid(dum_aps_awvalid), .m_axi_aps_awready(1'b0),
    .m_axi_aps_wdata(dum_aps_wdata), .m_axi_aps_wstrb(dum_aps_wstrb), .m_axi_aps_wlast(dum_aps_wlast), .m_axi_aps_wvalid(dum_aps_wvalid),
    .m_axi_aps_wready(1'b0), .m_axi_aps_bid(dum_aps_bid), .m_axi_aps_bresp(dum_aps_bresp), .m_axi_aps_bvalid(1'b0),
    .m_axi_aps_bready(dum_aps_bready),
    .m_axi_aps_arid(m_aps_arid), .m_axi_aps_araddr(m_aps_araddr), .m_axi_aps_arlen(m_aps_arlen), .m_axi_aps_arsize(m_aps_arsize),
    .m_axi_aps_arburst(m_aps_arburst), .m_axi_aps_arvalid(m_aps_arvalid), .m_axi_aps_arready(m_aps_arready),
    .m_axi_aps_rid(m_aps_rid), .m_axi_aps_rdata(m_aps_rdata), .m_axi_aps_rresp(m_aps_rresp), .m_axi_aps_rlast(m_aps_rlast),
    .m_axi_aps_rvalid(m_aps_rvalid), .m_axi_aps_rready(m_aps_rready),
    // ---- 主口（APS 读 + OUT 写 + SC 读改写 = 混合读写；由一个完整从机 u_ddr_main 承担）
    //   ★EV 已拆出独立主口 m_axi_ev_*（由 IP 内 DataMover#1 驱动），本口不再承载 EV
    .m_axi_awid(m_out_awid), .m_axi_awaddr(m_out_awaddr), .m_axi_awlen(m_out_awlen), .m_axi_awsize(m_out_awsize),
    .m_axi_awburst(m_out_awburst), .m_axi_awvalid(m_out_awvalid), .m_axi_awready(m_out_awready),
    .m_axi_wdata(m_out_wdata), .m_axi_wstrb(m_out_wstrb), .m_axi_wlast(m_out_wlast), .m_axi_wvalid(m_out_wvalid),
    .m_axi_wready(m_out_wready), .m_axi_bid(m_out_bid), .m_axi_bresp(m_out_bresp), .m_axi_bvalid(m_out_bvalid),
    .m_axi_bready(m_out_bready),
    .m_axi_arid(m_apx_arid), .m_axi_araddr(m_apx_araddr), .m_axi_arlen(m_apx_arlen), .m_axi_arsize(m_apx_arsize),
    .m_axi_arburst(m_apx_arburst), .m_axi_arvalid(m_apx_arvalid), .m_axi_arready(m_apx_arready),
    .m_axi_rid(m_apx_rid), .m_axi_rdata(m_apx_rdata), .m_axi_rresp(m_apx_rresp), .m_axi_rlast(m_apx_rlast),
    .m_axi_rvalid(m_apx_rvalid), .m_axi_rready(m_apx_rready),
    .irq(irq)
  );

  // ---------------- MIG 行为模型（仅 native 模式；替代真 MIG 的 native UI）
  //   地址折叠：scratch A=0x0500_0000 → 模型 16MB 处，B=0x0600_0000 → 折回 0（32MB 模型内两窗不重叠）
`ifdef NATIVE_SIM
  // ★MEM_KB 必须 ≥ scratch B 的结束地址：4K 档 SCRATCH_A@36MB、SCRATCH_B@46MB(+9.6MB=55.6MB)
  //   原先固定 32768(32MB) ⇒ 4K 档 scratch 全部越界 ⇒ 读回 X、量化写 0、absmax 卡死。
  //   720P 档 scratch 在 11/21MB，32MB 够用，所以这个缺陷只在 4K 档暴露。
  ui_slv_ddr #(.UI_DW(256), .ADDR_W(29), .MEM_KB(65536)) u_mig_model (
    .ui_clk(clk_ui), .ui_rst(reset_n === 1'b0),
    // ★地址必须给足位宽：模型 MEM_KB=32768(32MB) ⇒ 25 位。
    //   原来只取 20 位(1MB)，而 scratch 在 0xB0_0000(11MB) ⇒ native 模式下 SC/SCAN 的
    //   全部访问都被折回到 1MB 内的错误位置（SC 读写同样被折 ⇒ 自己和自己配平，掩盖问题；
    //   SCAN 则读到根本不是 scratch 的数据）。这是 native 仿真无法比对数据的根因之一。
    .app_addr(app_addr_s & 29'h1FF_FFFF), .app_cmd(app_cmd_s), .app_en(app_en_s), .app_rdy(app_rdy_s),
    .app_wdf_data(app_wdf_data_s), .app_wdf_wren(app_wdf_wren_s), .app_wdf_end(app_wdf_end_s),
    .app_wdf_mask(app_wdf_mask_s), .app_wdf_rdy(app_wdf_rdy_s),
    .app_rd_data(app_rd_data_s), .app_rd_data_end(app_rd_data_end_s),
    .app_rd_data_valid(app_rd_data_valid_s), .init_calib_complete(ddr_ready_s)
  );
`else
  assign ddr_ready_s = 1'b1;      // 非 native：桥空闲，仅给常量避免 X
`endif

  // ================================================================ AXI4 从设备（合规模型）
  //   协议引擎：rtl/tb/axi_slv_ram.sv（AW/W/B/AR/R 五通道独立、ready 不依赖自身 valid、
  //   B 只在整笔 WLAST 后产生、RLAST 严格落位、可注入反压/延迟/错误响应）。
  //   存储器仍在 TB 的 mem 阵列（组合读写口）⇒ golden 装载/比对零改动。
  // ★★3 主口拆分：3 个独立从机，**共享同一个 mem 数组**
  //   —— 地址段天然不重叠（EV=0x0100_xxxx / APS=0x0200_xxxx / OUT=0x0700_xxxx、0x0740_xxxx）
  //   —— 所以 golden 装载与三份输出比对逻辑**一行都不用改**（仍是同一个 mem）
  //   —— EV/APS 是纯读口：AW/W/B 侧接常量、s_bready=1
  //   —— OUT 是纯写口：AR/R 侧接常量、s_rready=1
  logic        ddr_ev_wr_en;   logic [63:0] ddr_ev_wr_addr;   logic [255:0] ddr_ev_wr_data;   logic [31:0] ddr_ev_wr_strb;
  logic [63:0] ddr_ev_rd_addr; logic [255:0] ddr_ev_rd_data;
  // ★主口（APS 读 + OUT 写 + SC 读写）合并成一个从机后，只需一组 mem 端口
  logic        ddr_main_wr_en;  logic [63:0] ddr_main_wr_addr;  logic [255:0] ddr_main_wr_data;  logic [31:0] ddr_main_wr_strb;
  logic [63:0] ddr_main_rd_addr;logic [255:0] ddr_main_rd_data;
  // ★APS 独立口（纯读）：只需读口
  logic [63:0] ddr_aps_rd_addr;logic [255:0] ddr_aps_rd_data;
  // APS 从机无写侧 ⇒ output 端口需要 wire 落点
  logic        dum_aps_wr_en;  logic [63:0] dum_aps_wr_addr;  logic [255:0] dum_aps_wr_data;  logic [31:0] dum_aps_wr_strb;

  // ---------------- EV 从机（纯读）
  axi_slv_ram #(.DATA_W(256), .ADDR_W(64), .ID_W(4), .STB_W(32), .MAXQ(16)) u_ddr_ev (
    .clk(clk), .reset_n(reset_n),
    .s_awid(4'd0), .s_awaddr(64'd0), .s_awlen(8'd0), .s_awsize(3'd0),
    .s_awburst(2'd0), .s_awvalid(1'b0), .s_awready(),
    .s_wdata(256'd0), .s_wstrb(32'd0), .s_wlast(1'b0),
    .s_wvalid(1'b0), .s_wready(),
    .s_bid(), .s_bresp(), .s_bvalid(), .s_bready(1'b1),
    .s_arid(m_ev_arid), .s_araddr(m_ev_araddr), .s_arlen(m_ev_arlen), .s_arsize(m_ev_arsize),
    .s_arburst(m_ev_arburst), .s_arvalid(m_ev_arvalid), .s_arready(m_ev_arready),
    .s_rid(m_ev_rid), .s_rdata(m_ev_rdata), .s_rresp(m_ev_rresp), .s_rlast(m_ev_rlast),
    .s_rvalid(m_ev_rvalid), .s_rready(m_ev_rready),
    .mem_wr_en(ddr_ev_wr_en), .mem_wr_addr(ddr_ev_wr_addr),
    .mem_wr_data(ddr_ev_wr_data), .mem_wr_strb(ddr_ev_wr_strb),
    .mem_rd_addr(ddr_ev_rd_addr), .mem_rd_data(ddr_ev_rd_data)
  );

  // ---------------- 主口从机（★完整读写：APS 读 + OUT 写 + SC 读改写）
  //   3 主口方案时这里是 u_ddr_aps(纯读) + u_ddr_out(纯写)；
  //   现在 APS/OUT 合回同一个 m_axi_* 口，必须由一个读写全能从机承担。
  axi_slv_ram #(.DATA_W(256), .ADDR_W(64), .ID_W(4), .STB_W(32), .MAXQ(16)) u_ddr_main (
    .clk(clk), .reset_n(reset_n),
    .s_awid(m_out_awid), .s_awaddr(m_out_awaddr), .s_awlen(m_out_awlen), .s_awsize(m_out_awsize),
    .s_awburst(m_out_awburst), .s_awvalid(m_out_awvalid), .s_awready(m_out_awready),
    .s_wdata(m_out_wdata), .s_wstrb(m_out_wstrb), .s_wlast(m_out_wlast),
    .s_wvalid(m_out_wvalid), .s_wready(m_out_wready),
    .s_bid(m_out_bid), .s_bresp(m_out_bresp), .s_bvalid(m_out_bvalid), .s_bready(m_out_bready),
    .s_arid(m_apx_arid), .s_araddr(m_apx_araddr), .s_arlen(m_apx_arlen), .s_arsize(m_apx_arsize),
    .s_arburst(m_apx_arburst), .s_arvalid(m_apx_arvalid), .s_arready(m_apx_arready),
    .s_rid(m_apx_rid), .s_rdata(m_apx_rdata), .s_rresp(m_apx_rresp), .s_rlast(m_apx_rlast),
    .s_rvalid(m_apx_rvalid), .s_rready(m_apx_rready),
    .mem_wr_en(ddr_main_wr_en), .mem_wr_addr(ddr_main_wr_addr),
    .mem_wr_data(ddr_main_wr_data), .mem_wr_strb(ddr_main_wr_strb),
    .mem_rd_addr(ddr_main_rd_addr), .mem_rd_data(ddr_main_rd_data)
  );

  // ---------------- APS 从机（纯读，独立主口 m_axi_aps_*）
`ifdef SMC_APS
  // ★接入板上同款 SmartConnect（S00 256b → M00 128b），复现真实位宽转换
  smc_aps_wrap #(.DATA_W(256), .ADDR_W(64), .ID_W(4), .STB_W(32), .MAXQ(16)) u_ddr_aps (
`else
  axi_slv_ram #(.DATA_W(256), .ADDR_W(64), .ID_W(4), .STB_W(32), .MAXQ(16)) u_ddr_aps (
`endif
    .clk(clk), .reset_n(reset_n),
    .s_awid(4'd0), .s_awaddr(64'd0), .s_awlen(8'd0), .s_awsize(3'd0),
    .s_awburst(2'd0), .s_awvalid(1'b0), .s_awready(),
    .s_wdata(256'd0), .s_wstrb(32'd0), .s_wlast(1'b0),
    .s_wvalid(1'b0), .s_wready(),
    .s_bid(), .s_bresp(), .s_bvalid(), .s_bready(1'b1),
    .s_arid(m_aps_arid), .s_araddr(m_aps_araddr), .s_arlen(m_aps_arlen), .s_arsize(m_aps_arsize),
    .s_arburst(m_aps_arburst), .s_arvalid(m_aps_arvalid), .s_arready(m_aps_arready),
    .s_rid(m_aps_rid), .s_rdata(m_aps_rdata), .s_rresp(m_aps_rresp), .s_rlast(m_aps_rlast),
    .s_rvalid(m_aps_rvalid), .s_rready(m_aps_rready),
    .mem_wr_en(dum_aps_wr_en), .mem_wr_addr(dum_aps_wr_addr), .mem_wr_data(dum_aps_wr_data), .mem_wr_strb(dum_aps_wr_strb),
    .mem_rd_addr(ddr_aps_rd_addr), .mem_rd_data(ddr_aps_rd_data)
  );

  // ---------------- DataMover#1（EV）观测计数器 ----------------
  int c_dm_ar = 0, c_dm_cmd = 0, c_dm_mv = 0, c_dm_bad = 0;
  // ★evt 阶段诊断：DataMover 侧 AR 笔数 / stream 握手数 / evt_reader 状态停留
  int c_ev_ar = 0, c_ev_mv = 0, c_ev_state = 0;
  int c_no_rdy = 0, c_no_tv = 0;
  int c_st[16];
  always_ff @(posedge clk) begin
    if (dut.ev_rd_req) c_ev_state <= c_ev_state + 1;
    if (dut.m_axi_ev_arvalid && dut.m_axi_ev_arready) c_ev_ar <= c_ev_ar + 1;
    if (dut.dm_ev_m_tvalid && dut.dm_ev_m_tready)       c_ev_mv  <= c_ev_mv + 1;
    if (!dut.ev_rd_ready)  c_no_rdy  <= c_no_rdy + 1;
    if (!dut.dm_ev_m_tvalid) c_no_tv  <= c_no_tv + 1;
    c_st[dut.u_evt_reader.state] <= c_st[dut.u_evt_reader.state] + 1;
  end
  logic [31:0] dm_exp_head;
  always_comb begin
    // ★AXI4 字节通道规则：s_rdata[(lane+i)*8] = mem[addr+i]
    //   ⇒ 低位字节是 mem[addr+0]（与 axi_slv_ram 的拼法一致）
    dm_exp_head = {mem[ddr_ev_rd_addr[25:0] + 3],
                   mem[ddr_ev_rd_addr[25:0] + 2],
                   mem[ddr_ev_rd_addr[25:0] + 1],
                   mem[ddr_ev_rd_addr[25:0]]};
  end
  always_ff @(posedge clk) begin
    if (dut.m_axi_ev_arvalid && dut.m_axi_ev_arready) begin
      c_dm_ar  <= c_dm_ar + 1;
      if (c_dm_ar < 10)
        $display("[dm] AR#%0d addr=%h len=%0d size=%0d burst=%b",
                 c_dm_ar, dut.m_axi_ev_araddr, dut.m_axi_ev_arlen,
                 dut.m_axi_ev_arsize, dut.m_axi_ev_arburst);
    end
    if (dut.dm_ev_cmd_tvalid && dut.dm_ev_cmd_tready) begin
      c_dm_cmd <= c_dm_cmd + 1;
      if (c_dm_cmd < 4)
        $display("[dm] CMD#%0d btt=%0d addr=%h eof=%b",
                 c_dm_cmd, dut.dm_ev_cmd_tdata[15:0],
                 dut.dm_ev_cmd_tdata[63:32], dut.dm_ev_cmd_tdata[30]);
    end
    if (dut.dm_ev_m_tvalid && dut.dm_ev_m_tready) begin
      c_dm_mv  <= c_dm_mv + 1;
      // ★直接比对：收到的 beat 必须等于从机当前读地址处的 mem 内容（比 4 字节头）
      if (dut.dm_ev_m_tdata[31:0] !== dm_exp_head) begin
        c_dm_bad <= c_dm_bad + 1;
        if (c_dm_bad < 6)
          $display("[dm] DATA MISMATCH beat#%0d ar=%h rd=%h got=%h exp=%h",
                   c_dm_mv, dut.m_axi_ev_araddr, ddr_ev_rd_addr,
                   dut.dm_ev_m_tdata[31:0], dm_exp_head);
      end
    end
  end

  // ---------------- 共享 mem：2 个写口（EV 独立口 + 主口，地址不重叠）+ 2 个组合读口
  //   用 always（非 always_ff）：mem 还要在上电时被 initial 清零，always_ff 不允许混驱。
  always @(posedge clk) begin
    if (ddr_ev_wr_en)
      for (int i = 0; i < 32; i++)
        if (ddr_ev_wr_strb[i]) mem[ddr_ev_wr_addr[25:0] + i] <= ddr_ev_wr_data[i*8 +: 8];
    if (ddr_main_wr_en)
      for (int i = 0; i < 32; i++)
        if (ddr_main_wr_strb[i]) mem[ddr_main_wr_addr[25:0] + i] <= ddr_main_wr_data[i*8 +: 8];
  end

  // 存储器读：组合（旧模型 m_ev_rdata 也是当拍由 mem 组合拼出，保持逐拍一致）
  always_comb for (int i = 0; i < 32; i++) ddr_ev_rd_data[i*8 +: 8]   = mem[ddr_ev_rd_addr[25:0]   + i];
  always_comb for (int i = 0; i < 32; i++) ddr_main_rd_data[i*8 +: 8] = mem[ddr_main_rd_addr[25:0] + i];
  always_comb for (int i = 0; i < 32; i++) ddr_aps_rd_data[i*8 +: 8] = mem[ddr_aps_rd_addr[25:0] + i];

  // ---- AXI 协议检查（上板对齐用）--------------------------------------------
  //   本从模型为了保持历史逐拍行为，**不检查** 4KB 跨界、也不校验 W beat 数与 AWLEN，
  //   而真实从口（ZynqMP HP0 / axi_dwidth / SmartConnect）会拒绝这类事务（SLVERR 或直接
  //   不回响应 ⇒ 上板 hang）。这里补两条检查，让仿真就能暴露。
  int unsigned pc_4kb  = 0;
  int unsigned pc_wlen = 0;
  int unsigned pc_awov = 0;      // 上一笔 W burst 未完成又发新 AW
  int unsigned pc_worp = 0;      // 无未完成 AW 却给 WVALID
  logic        aw_pend = 1'b0;
  logic [7:0]  aw_len_q;
  int unsigned wbeats  = 0;

  always_ff @(posedge clk) begin
    if (m_ev_arvalid && m_ev_arready) begin
      if ((32'(m_ev_araddr[11:0]) + ((32'(m_ev_arlen) + 32'd1) << m_ev_arsize)) > 32'h1000) begin
        pc_4kb <= pc_4kb + 1;
        if (pc_4kb < 8)
          $display("[axi-chk] !!! AR 跨 4KB 边界：addr=%h len=%0d size=%0d @%0t",
                   m_ev_araddr, m_ev_arlen, m_ev_arsize, $time);
      end
    end
    if (m_out_awvalid && m_out_awready) begin
      /* ★ 关键断言：同一 AWID（本设计恒 0）下，上一笔 burst 的 W 数据必须整笔发完
         （WLAST 已握手）才能发下一个 AW。硬件上"活信号导致 AWLEN 与实发拍数不一致"
         时，正是表现为"新 AW 与上一笔未完成的 W 重叠"——真实从口会永久等第 2 拍。 */
      if (aw_pend) begin
        pc_awov <= pc_awov + 1;
        if (pc_awov < 8)
          $display("[axi-chk] !!! AW 与上一笔未完成的 W burst 重叠：上一笔 awlen=%0d 已发 %0d 拍（应 %0d 拍）@%0t",
                   aw_len_q, wbeats, int'(aw_len_q) + 1, $time);
      end
      if ((32'(m_out_awaddr[11:0]) + ((32'(m_out_awlen) + 32'd1) << m_out_awsize)) > 32'h1000) begin
        pc_4kb <= pc_4kb + 1;
        if (pc_4kb < 8)
          $display("[axi-chk] !!! AW 跨 4KB 边界：addr=%h len=%0d size=%0d @%0t",
                   m_out_awaddr, m_out_awlen, m_out_awsize, $time);
      end
      aw_pend  <= 1'b1;
      aw_len_q <= m_out_awlen;
      wbeats   <= 0;
    end
    if (m_out_wvalid && m_out_wready) begin
      wbeats <= wbeats + 1;
      if (m_out_wlast && aw_pend && ((wbeats + 1) != (int'(aw_len_q) + 1))) begin
        pc_wlen <= pc_wlen + 1;
        if (pc_wlen < 8)
          $display("[axi-chk] !!! W beat 数与 AWLEN 不符：awlen=%0d 实发=%0d @%0t",
                   aw_len_q, wbeats + 1, $time);
      end
      if (m_out_wlast) aw_pend <= 1'b0;
    end
  end

  // 无未完成 AW 却给 WVALID（数据无归属）
  always_ff @(posedge clk) begin
    if (m_out_wvalid && !aw_pend && !m_out_wready) begin end
    if (m_out_wvalid && !aw_pend && (wbeats == 0)) begin
      pc_worp <= pc_worp + 1;
      if (pc_worp < 8)
        $display("[axi-chk] !!! WVALID 出现但无未完成的 AW @%0t", $time);
    end
  end

  final begin
    $display("[axi-chk] 汇总：4KB 越界=%0d  W-beat/AWLEN 不符=%0d  AW 重叠=%0d  W 无归属=%0d",
             pc_4kb, pc_wlen, pc_awov, pc_worp);
  end

  // ================================================================ 任务
  // ================================================================ AXI4 协议检查器（轻量，替代 VIP）
  //   覆盖：VALID 稳定性 / burst 不跨 4KB / RW beat 数配平 / B 配平
  int pc_err;
  axi_protocol_checker_lite #(.ADDR_W(64), .DATA_W(256)) u_pc (
    .clk(clk), .reset_n(reset_n),
    .m_awaddr(m_out_awaddr), .m_awlen(m_out_awlen), .m_awsize(m_out_awsize),
    .m_awvalid(m_out_awvalid), .m_awready(m_out_awready),
    .m_wdata(m_out_wdata), .m_wstrb(m_out_wstrb), .m_wlast(m_out_wlast),
    .m_wvalid(m_out_wvalid), .m_wready(m_out_wready),
    .m_bvalid(m_out_bvalid), .m_bready(m_out_bready),
    .m_araddr(m_ev_araddr), .m_arlen(m_ev_arlen), .m_arsize(m_ev_arsize),
    .m_arvalid(m_ev_arvalid), .m_arready(m_ev_arready),
    .m_rvalid(m_ev_rvalid), .m_rlast(m_ev_rlast), .m_rready(m_ev_rready),
    .err_cnt(pc_err)
  );

  // ★TMP-DBG：顶层状态机变化追踪
  logic [2:0] tb_tstate_d = 3'd0;
  always @(posedge clk) if (dut.tstate != tb_tstate_d) begin
    tb_tstate_d <= dut.tstate;
    $display("[tb] tstate -> %0d @%0t (clear_en=%b clr_busy=%b clr_req=%b clr_done=%b outstd=%0d clrbeats=%0d)",
             dut.tstate, $time, dut.clear_en, dut.clr_busy, dut.clr_wr_req, dut.clr_done,
             dut.mux_outstanding, dut.clr_beats_issued);
  end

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
  // ★§98：按"数据实际落在哪个模型"选读源
  //   · event_out / ldr_out：由 IP 主口经 AXI 写出 ⇒ 在 TB 的 mem[]（AXI 从机）
  //   · scratch / voxel    ：native 下由 u_mux_ui 经 ui 通道写 ⇒ 在 u_mig_model 的内部 mem
  //   之前 voxel 一直从 TB 的 mem[] 读，native 下那里根本没有 SC 累加结果 ⇒ 必然 FAIL。
  // ★§102：只用显式 use_ui 决定读源，**不再按地址猜**
  //   之前用"a 落在 [SCRATCH_A_BASE, +10MB)"判断，而 native 下 SCRATCH_A_BASE=0
  //   ⇒ event_out(4M) / ldr_out(6.5M) 也被误判成 scratch ⇒ 从 ui 模型读 ⇒ 全错。
  function automatic [7:0] rd8(input [63:0] a, input bit use_ui = 1'b0);
`ifdef NATIVE_SIM
    if (use_ui) rd8 = u_mig_model.peek8(a);   // 例化在 TB 顶层，不在 dut 下
    else        rd8 = mem[a[25:0]];
`else
    rd8 = mem[a[25:0]];                        // 非 native：SC 也走 AXI，两块等价
`endif
  endfunction

  task automatic compare_file(input string path, input [63:0] addr,
      input int nbytes, input string tag, input bit use_ui = 1'b0);
    int fd, nread, mism, i;
    int unsigned a;
    bit u_ui;
    // ★§102：voxel* 的比对目标是 scratch —— native 下它在 u_mig_model 里
    u_ui = use_ui || ((tag.len() >= 5) && (tag.substr(0, 4) == "voxel"));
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
          if (rd8(addr + nread + i, u_ui) !== io_chunk[i]) begin
            if (mism < 8)
              $display("[cmp] %-12s diff @%0d: exp=%02x got=%02x",
                       tag, nread + i, io_chunk[i], rd8(addr + nread + i, u_ui));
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

  // ================================================================ 写/SC 握手计数（超时探针打印）
  int c_sc_gnt = 0, c_sc_rdval = 0, c_sc_done = 0, c_aw_hs = 0, c_b_hs = 0, c_out_done = 0;
  int c_push = 0, c_pop = 0, c_orphan = 0, c_fifo_max = 0;
  // ★§99：voxel 区域抽样校验和 —— 判定"voxel 写完之后是否被别的写覆盖"
  //   判据：若区域内容 == 写入内容，则按 32B 块异或 == abs_xor_d（同窗口内）；
  //         若不等 ⇒ 写之后被覆盖（CLEAR / B 面 / LDR 输出等）。
  // ★§139b：`region_xor` 原来调用 rd8 时没传 use_ui ⇒ 恒读 TB 的 mem[]。
  //   native 下 scratch 在 u_mig_model 里（mem[] 该区域是残留/0）
  //   ⇒ 两次取的指纹都是"mem[] 的值"⇒ `PINGPONG OK` 是**假结论**，
  //     不变式 9（A 面不被窗 n+1 破坏）从未被真正验证过。
  //   修法：默认 use_ui=1（非 NATIVE_SIM 时 rd8 内部会忽略该参数，行为不变）。
  function automatic [255:0] region_xor(input [63:0] base, input int nblk,
                                        input bit use_ui = 1'b1);
    region_xor = '0;
    for (int k = 0; k < nblk; k++)
      for (int b = 0; b < 32; b++)
        region_xor[b*8 +: 8] ^= rd8(base + k*32 + b, use_ui);
  endfunction

  // ★§95：分段采样指纹 —— 看差异的空间分布（不做 9.6MB 全量 dump，避免仿真过慢）
  //   把 scratch 均分成 8 段，每段取 256 个采样点（步长 段长/256）算异或指纹。
  //   两模式各打印一次，对比哪几段不同 ⇒ 判断是"局部块错"还是"整体偏移"。
  task automatic seg_report(input [63:0] base, input string tag);
    int seg_len, step;
    // ★§96：扫 19.2 MB（A 面 + B 面），16 段×1.2MB —— 确认数据是否落在另一面
    seg_len = 19_200_000 / 16;
    step    = seg_len / 256;
    for (int s = 0; s < 16; s++) begin
      logic [31:0] h;
      h = '0;
      for (int k = 0; k < 256; k++)
        h = {rd8(base + s*seg_len + k*step, 1'b1), h[31:8]};
      $display("[tb] SEG %s seg%0d(base=%0d KB)=%h", tag, s, (s*seg_len)/1024, h);
    end
  endtask

  // ★§51.4：累计计数（判断"数据没来"vs"来了没路由"，不能靠单点快照）
  int c_ui_valid = 0, c_scan_valid = 0, c_m_rvalid = 0, c_scan_last = 0;
  // ★§67 端到端对齐探针（用户方法论）：先定界再上下游同时取证，不做单假设验证
  //   只在第二窗 row==2（卡死那一行）窗口内打印，一次运行拿到 LDR→MUX→AR→R→IFQ 的同拍视图
  // ★§79：波形一次探查 IFQ 条目生命周期（EV 数据是否因条目提前出队而丢弃）
  //   触发：native 下 evt_reader 已在 S_STREAM(2)，且 IFQ 发生首次出队（ifq_rp != 0）
  //   只 dump 600 拍 ⇒ 文件小、可精确解析"条目出队那一刻 evt_reader 收到多少拍"
`ifdef NATIVE_SIM
  int  ev_ifq_n  = 0;
  bit  ev_vcd_on = 1'b0;
  always @(posedge clk) begin
    // ★§79.4：抓"卡死态"本身 —— 缓冲空 + 已读入大量拍 + 仍在 S_STREAM
    if (!ev_vcd_on && (dut.u_evt_reader.state == 4'd2) && !dut.u_evt_reader.beat_buf_v
        && (dut.u_evt_reader.beat_cnt > 32'd1000)) begin
      $dumpfile("ev_ready.vcd");
      $dumpvars(0, tb_efhi_preprocess.dut);        // 整个 top（含 evt_reader/引擎/mux）
      ev_vcd_on <= 1'b1;
      ev_ifq_n  <= 0;
      $display("[dbg] === EV/IFQ VCD triggered @%0t ===", $time);
    end else if (ev_vcd_on && (ev_ifq_n <= 600)) begin
      ev_ifq_n <= ev_ifq_n + 1;
      if (ev_ifq_n == 600) begin
        $dumpoff;
        $display("[dbg] === EV/IFQ VCD closed @%0t ===", $time);
      end
    end
  end
`endif
  // ★§90：SC 通路活跃度计数 —— 区分"引擎没发请求" vs "请求没人受理"
  int rmw_req_n  = 0;    // acc_rmw_req 为高的拍数
  int rmw_gnt_n  = 0;    // sc_gnt 为高的拍数
  int rmw_ack_n  = 0;    // acc_done 为高的拍数
  always @(posedge clk) begin
    if (dut.acc_rmw_req) rmw_req_n <= rmw_req_n + 1;
    if (dut.sc_gnt)      rmw_gnt_n <= rmw_gnt_n + 1;
    if (dut.acc_done)    rmw_ack_n <= rmw_ack_n + 1;
  end
  // ★§91：SC 读改写数据对照探针
  //   目的：native 与 AXI 各跑一次，对比"同一笔 SC"的 lane/取数/写数是否一致。
  //   两条路径的层次不同：native 的 SC 在 u_mux_ui 内，AXI 的在 u_ev_mux 内，
  //   但内部信号名相同（sc_addr_q / sc_lane_q / sc_sel_q / sc_off_lo）。
`ifdef NATIVE_SIM
  `define MUXSC dut.g_ui_chan.u_mux_ui
`else
  `define MUXSC dut.u_axi_mux
`endif
  int sc_done_n = 0;
  int sc_hit_n  = 0;
  always @(posedge clk) begin
    if (dut.acc_done) begin
      sc_done_n <= sc_done_n + 1;
      // ★ 只在"读回旧值非零"时采样 —— 这才是真正检验 RMW 累加正确性的点
      if ((dut.acc_rdata_lo != 32'd0) && (sc_hit_n < 5)) begin
        sc_hit_n <= sc_hit_n + 1;
        $display("[tb] SCDAT hit#%0d n=%0d addr=%h lane=%0d sel=%0d offlo=%0d | rdata_lo=%h wdata_lo=%h",
                 sc_hit_n, sc_done_n, `MUXSC.sc_addr_q, `MUXSC.sc_lane_q, `MUXSC.sc_sel_q,
                 `MUXSC.sc_off_lo, dut.acc_rdata_lo, dut.eng_rmw_lo[31:0]);
      end
    end
  end
  // ★§92：SCAN 读数据探针 —— 检验"SC 写入是否对 SCAN 可见"
  //   SC 自己能读到自己之前的写（§91 已证），但 SCAN 未必能。
  //   对比两种模式的前 5 拍扫描数据：若不同 ⇒ 写/读地址解释不一致或写未落地。
  int scan_n = 0;
  int scan_nz = 0;
  always @(posedge clk) begin
    if (dut.u_absmax_quant.rd_valid) begin
      scan_n <= scan_n + 1;
      // 只在"非零数据"时采样 —— 零区无法区分两种模式
      if ((dut.u_absmax_quant.rd_data != {256{1'b0}}) && (scan_nz < 5)) begin
        scan_nz <= scan_nz + 1;
        $display("[tb] SCAND nz#%0d n=%0d addr=%h | d[31:0]=%h d[63:32]=%h d[255:224]=%h",
                 scan_nz, scan_n, dut.u_absmax_quant.rd_addr,
                 dut.u_absmax_quant.rd_data[31:0],
                 dut.u_absmax_quant.rd_data[63:32],
                 dut.u_absmax_quant.rd_data[255:224]);
      end
    end
  end
  int dbg_n = 0;
  int row2_seen = 0;
  bit vcd_on = 1'b0;
  always @(posedge clk) begin
    // ★触发点必须在**行首**（rbeat==0），且锁定第二窗。
    //   用"第几次进入 row==2"区分窗口（第一窗一次、第二窗一次），比地址位判据可靠。
    //   之前用 rbeat>=110 触发 ⇒ 只 dump 到卡死后稳定态，看不到丢失的那 8 拍。
    if (!vcd_on && (dut.u_ldr.row == 8'd2) && (dut.u_ldr.rbeat == 8'd0)) begin
      row2_seen <= row2_seen + 1;
      if (row2_seen >= 1) begin           // 第 2 次进入 row==2 ⇒ 第二窗
        $dumpfile("aps_hang.vcd");
        $dumpvars(0, tb_efhi_preprocess.dut.u_ldr);
        $dumpvars(0, tb_efhi_preprocess.dut.u_axi_mux);
        vcd_on <= 1'b1;
        $display("[dbg] === VCD dump triggered: 2nd window row=2, base=%h stride=%0d ===",
                 dut.u_ldr.aps_base, dut.u_ldr.aps_stride);
      end
    end
    if (vcd_on && dbg_n < 400) begin
      $display("[dbg] %0t | LDR st=%0d row=%0d rbeat=%0d hold=%b rv=%b rl=%b | MUX rdst=%0d ctx=%b rem=%0d apsact=%b rxrem=%0d lastseg=%b avl=%b alst=%b | AR av=%b ar=%b ad=%h len=%0d src=%0d | R rv=%b rl=%b | IFQ c=%0d hb=%0d",
               $time,
               dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.rd_hold,
               dut.u_ldr.rd_valid, dut.u_ldr.rd_last,
               dut.u_axi_mux.rd_st,
               dut.u_axi_mux.aps_ctx_active, dut.u_axi_mux.aps_rem_q,
               dut.u_axi_mux.aps_rd_active, dut.u_axi_mux.aps_rx_rem,
               dut.u_axi_mux.aps_last_seg,
               dut.u_axi_mux.aps_rd_valid, dut.u_axi_mux.aps_rd_last,
               dut.m_axi_ev_arvalid, dut.m_axi_ev_arready, dut.m_axi_ev_araddr, dut.m_axi_ev_arlen,
               dut.u_axi_mux.ar_src_q,
               dut.m_axi_ev_rvalid, dut.m_axi_ev_rlast,
               dut.u_axi_mux.ifq_cnt, dut.u_axi_mux.ifq_hbeats);
      dbg_n <= dbg_n + 1;
    end
  end
  int c_scan_ack = 0, c_scan_req = 0, c_scan_act = 0;
  // ★§53：在 rd_kind==K_SCAN 期间分别统计"数据从 ui 回"与"从 AXI 回"
  //   ui_valid_cnt=208577 恰好=SC 的 104287×2 ⇒ 怀疑 SCAN 的 128 拍走的是 AXI 而非 ui
  int c_scan_ui = 0, c_scan_axi = 0;
  always @(posedge clk) begin
    if (dut.u_axi_mux.ui_rd_valid)  c_ui_valid   <= c_ui_valid + 1;
    if (dut.scan_rd_valid)          c_scan_valid <= c_scan_valid + 1;
    if (dut.m_axi_ev_rvalid)           c_m_rvalid   <= c_m_rvalid + 1;
    if (dut.scan_rd_last)           c_scan_last  <= c_scan_last + 1;
    if (dut.u_axi_mux.scan_rd_ack)  c_scan_ack   <= c_scan_ack + 1;
    if (dut.u_axi_mux.scan_rd_req)  c_scan_req   <= c_scan_req + 1;
    // ★§53：SCAN 上下文期间数据从哪个口回来（ui 还是 AXI）
    if (dut.u_axi_mux.rd_kind_q == 2'd1) begin
      if (dut.u_axi_mux.ui_rd_valid) c_scan_ui  <= c_scan_ui + 1;
      if (dut.m_axi_ev_rvalid)          c_scan_axi <= c_scan_axi + 1;
    end
  end
  // ★§63.4：无条件 AR 探针 —— 直接回答"第 2 段到底有没有发出 AR、来源是什么"
  //   只抓与 APS 相关的（aps_ctx_active 或 ar_src==2），否则会被 EV 的 AR 淹没
  int apr_n = 0;
  always @(posedge clk) begin
    if (dut.m_axi_ev_arvalid && dut.m_axi_ev_arready && apr_n < 200 &&
        (dut.u_axi_mux.aps_ctx_active || (dut.u_axi_mux.ar_src_q == 2'd2))) begin
      $display("[ev] AR_FIRE @%0t addr=%h len=%0d ar_src=%0d | aps_ctx=%b aps_rem=%0d rd_act=%b sc_hi=%b",
               $time, dut.m_axi_ev_araddr, dut.m_axi_ev_arlen, dut.u_axi_mux.ar_src_q,
               dut.u_axi_mux.aps_ctx_active, dut.u_axi_mux.aps_rem_q,
               dut.u_axi_mux.rd_active, dut.u_axi_mux.sc_hi_req);
      apr_n <= apr_n + 1;
    end
  end
  // ★§60.3：APS 段结束后连续跟踪若干拍，判断第 2 段为何不发起（A: ctx 被清 / B: rd_st 非 IDLE）
  int aps_trace_n = 0, aps_trace_total = 0;
  always @(posedge clk) begin
    if (aps_trace_total < 200) begin
      if (dut.u_axi_mux.aps_rd_active && dut.m_axi_ev_rvalid && dut.m_axi_ev_rlast) begin
        aps_trace_n <= 8;
      end else if (aps_trace_n > 0) begin
        $display("[ev] APS_TRACE @%0t rd_st=%0d ctx=%b rem=%0d ifq_empty=%b | sc_busy=%b ev_req=%b | arv=%b arr=%b",
                 $time, dut.u_axi_mux.rd_st, dut.u_axi_mux.aps_ctx_active,
                 dut.u_axi_mux.aps_rem_q, dut.u_axi_mux.ifq_empty,
                 dut.u_axi_mux.sc_busy, dut.ev_rd_req,
                 dut.m_axi_ev_arvalid, dut.m_axi_ev_arready);
        aps_trace_n     <= aps_trace_n - 1;
        aps_trace_total <= aps_trace_total + 1;
      end
    end
  end
  // ★§59.4：APS 段结束时 IFQ 的记账现场 —— 判断"条目为什么没出队"
  int aps_rx_n = 0;
  always @(posedge clk) begin
    if (dut.u_axi_mux.aps_rd_active && dut.m_axi_ev_rvalid && dut.m_axi_ev_rlast && aps_rx_n < 30) begin
      $display("[ev] APS_RLAST @%0t ifq_cnt=%0d hbeats=%0d hlast=%b r_last_e=%b | src_iss=%0d lastreq=%b rx_rem=%0d",
               $time, dut.u_axi_mux.ifq_cnt, dut.u_axi_mux.ifq_hbeats,
               dut.u_axi_mux.ifq_hlast, dut.u_axi_mux.r_last_e,
               dut.u_axi_mux.ar_src_iss_q,
               dut.u_axi_mux.ifq_lastreq[dut.u_axi_mux.ifq_rp],
               dut.u_axi_mux.aps_rx_rem);
      aps_rx_n <= aps_rx_n + 1;
    end
  end
  // ★§57.4：APS 发起/接收事件探针 —— 判断一行 120 拍是否分成 2 段、每段拍数对不对
  //   一行 = 120 拍（3840B/32B）；跨界时应为 2 段（如 8 + 112）
  int aps_ev_n = 0;
  always @(posedge clk) begin
    if (dut.u_axi_mux.aps_ar_enq && aps_ev_n < 60) begin
      // 注意：aps_last_seg 在本拍末才锁存 ⇒ 打印到的是"上一段"的值；故另打印本段应有的判定
      $display("[ev] APS_AR @%0t addr=%h seg_len=%0d(beats=%0d) rem_q=%0d ctx=%b | last_seg(prev)=%b",
               $time, dut.u_axi_mux.aps_addr_q, dut.u_axi_mux.seg_len,
               32'(dut.u_axi_mux.seg_len) + 32'd1, dut.u_axi_mux.aps_rem_q,
               dut.u_axi_mux.aps_ctx_active, dut.u_axi_mux.aps_last_seg);
      aps_ev_n <= aps_ev_n + 1;
    end
  end
  // ★§53.4：带时间戳的事件探针 —— 回答"SCAN 的 AR 从哪个口出去、数据从哪回来"
  //   前 40 条足够（避免刷屏），用计数限流
  int ev_n = 0;
  always @(posedge clk) begin
    if (dut.u_axi_mux.scan_rd_ack) begin
      $display("[ev] scan_ack  @%0t beats=%0d addr=%h", $time,
               dut.u_axi_mux.scan_rd_beats, dut.u_axi_mux.scan_rd_addr);
      ev_n <= ev_n + 1;
    end else if (ev_n < 40 && dut.m_axi_ev_arvalid && dut.m_axi_ev_arready) begin
      $display("[ev] AXI_AR    @%0t addr=%h len=%0d src=%0d kind=%0d",
               $time, dut.m_axi_ev_araddr, dut.m_axi_ev_arlen,
               dut.u_axi_mux.ar_src_q, dut.u_axi_mux.rd_kind_q);
      ev_n <= ev_n + 1;
    end else if (ev_n < 40 && dut.u_axi_mux.ui_rd_req) begin
      $display("[ev] UI_RD_REQ @%0t addr=%h beats=%0d src=%0d kind=%0d",
               $time, dut.u_axi_mux.ui_rd_addr, dut.u_axi_mux.ui_rd_beats,
               dut.u_axi_mux.ar_src_q, dut.u_axi_mux.rd_kind_q);
      ev_n <= ev_n + 1;
    end
  end

  // ---- [§1.4] 每事件 SC 相位拆解：gap(授权前) / rd(读) / merge(合并+AW) / wr(W+B+done) ----
  int unsigned ph_gap = 0, ph_rd = 0, ph_merge = 0, ph_wr = 0, ph_n = 0;
  int unsigned t_gnt = 0, t_rdv = 0, t_aw = 0, t_done = 0;
  logic        q_rdv_wait = 1'b0, q_aw_wait = 1'b0;
  always_ff @(posedge clk) begin
    if (dut.u_axi_mux.sc_gnt) begin
      ph_gap     <= ph_gap + (perf_c - t_done);
      t_gnt      <= perf_c;
      q_rdv_wait <= 1'b1;
    end
    if (dut.u_axi_mux.sc_rd_val && q_rdv_wait) begin
      ph_rd      <= ph_rd + (perf_c - t_gnt);
      t_rdv      <= perf_c;
      q_rdv_wait <= 1'b0;
      q_aw_wait  <= 1'b1;
    end
    if (dut.u_axi_mux.aw_hs && dut.u_axi_mux.wr_is_sc && q_aw_wait) begin
      ph_merge   <= ph_merge + (perf_c - t_rdv);
      t_aw       <= perf_c;
      q_aw_wait  <= 1'b0;
    end
    if (dut.u_axi_mux.sc_done) begin
      ph_wr  <= ph_wr + (perf_c - t_aw);
      t_done <= perf_c;
      ph_n   <= ph_n + 1;
    end
  end

  // ================================================================ 写 FIFO 明细跟踪（前 32 笔）
  always_ff @(posedge clk) begin
    if (dut.u_axi_mux.aw_hs && c_aw_hs < 32)
      $display("[atrace] aw#%0d @%0t wp=%0d is_sc=%b final=%b sc_2b=%b beat=%b fifo_cnt=%0d",
               c_aw_hs, $time, dut.u_axi_mux.wr_fifo_wp, dut.u_axi_mux.wr_is_sc, dut.u_axi_mux.wr_final,
               dut.u_axi_mux.sc_2beat_ok, dut.u_axi_mux.sc_wr_beat, dut.u_axi_mux.wr_fifo_cnt);
    if (dut.u_axi_mux.b_hs && c_b_hs < 32)
      $display("[btrace] b#%0d  @%0t rp=%0d is_sc=%b final=%b fifo_cnt=%0d sc_done=%b",
               c_b_hs, $time, dut.u_axi_mux.wr_fifo_rp,
               dut.u_axi_mux.wr_ctx_is_sc[dut.u_axi_mux.wr_fifo_rp],
               dut.u_axi_mux.wr_ctx_final[dut.u_axi_mux.wr_fifo_rp],
               dut.u_axi_mux.wr_fifo_cnt, dut.u_axi_mux.sc_done);
  end
  always_ff @(posedge clk) begin
    if (dut.u_axi_mux.sc_gnt)                                       c_sc_gnt   <= c_sc_gnt + 1;
    if (dut.u_axi_mux.sc_rd_val)                                    c_sc_rdval <= c_sc_rdval + 1;
    if (dut.u_axi_mux.sc_done)                                      c_sc_done  <= c_sc_done + 1;
    if (dut.u_axi_mux.m_axi_awvalid && dut.u_axi_mux.m_axi_awready) c_aw_hs    <= c_aw_hs + 1;
    if (dut.u_axi_mux.m_axi_bvalid  && dut.u_axi_mux.m_axi_bready)  c_b_hs     <= c_b_hs + 1;
    if (dut.u_axi_mux.out_wr_done)                                  c_out_done <= c_out_done + 1;
    if (dut.u_axi_mux.aw_hs && !dut.u_axi_mux.wr_full)              c_push     <= c_push + 1;
    if (dut.u_axi_mux.b_hs  && !dut.u_axi_mux.wr_empty)             c_pop      <= c_pop + 1;
    if (dut.u_axi_mux.b_hs  &&  dut.u_axi_mux.wr_empty)             c_orphan   <= c_orphan + 1;
    if (dut.u_axi_mux.wr_fifo_cnt > c_fifo_max)                      c_fifo_max <= dut.u_axi_mux.wr_fifo_cnt;
  end

  // ================================================================ 中止用例专用的 tstate 时间线
  //   +ABORT_US>0 时由 initial 置 1；记录每次状态跳变（含 accepted / 事件状态 / 主口占用）
  bit         abort_dbg = 1'b0;
  logic [2:0] tst_q     = 3'd0;
  logic [3:0] flg_q     = 4'h0;
  logic [3:0] flg_now;
  always @(posedge clk) begin
    if (abort_dbg && dut.tstate !== tst_q) begin
      $display("[tb] tstate %0d -> %0d @%0t  accepted=%0d evt_state=%0d mux_outstanding=%0d ev_done_w=%b",
               tst_q, dut.tstate, $time, dut.accepted, dut.u_evt_reader.state, dut.mux_outstanding, dut.ev_done_w);
      tst_q <= dut.tstate;
    end
    flg_now = {dut.abort_pending, dut.wd_expired, dut.wd_timeout, dut.dp_reset_n};
    if (abort_dbg && flg_now !== flg_q) begin
      $display("[tb] flags {abort_pending,wd_expired,wd_timeout,dp_reset_n} = %b @%0t  tstate=%0d drain_ok=%b",
               flg_now, $time, dut.tstate, dut.drain_ok);
      flg_q <= flg_now;
    end
  end

  // ================================================================ 主流程
  string       golden_dir = "out_golden_small";
  // ★native 整机需要比 AXI 单模式更多的拍数：EV+LDR 之后还要做 SCAN(9.6MB 读)+量化
  //   实测 @50069805000(≈500 万拍) 时 scan_ack 才刚发生 ⇒ SCAN 一步都没跑就撞上限
  //   （且 +MAX_CYCLES 的 plusarg 未被解析，一直用默认值）
  int          max_cycles = 100_000_000;
  int          fd, n, nrec, i;
  logic [31:0] rd;
  logic [63:0] tmin;
  int          win_idx;             // v2：窗在帧内的序号（+WIN_IDX=n ✓）
  logic [63:0] t_end;               // v2：窗终点 = 帧首 ts + (n+1)*T ✓

  initial begin
    string ldr_frame = "0000";
    string real_quant  = "";                 // +REAL_QUANT=<dir>：量化阶段真实数据用例（交付包 .npy 镜像）
    int    wd_cycles = 0;                    // 看门狗阈值（0 = 禁用）
    int    pp_check  = 0;                    // 1 = 追加第二窗验证 ping-pong 双 scratch
    int    abort_us  = 0;                    // +ABORT_US=<n>：n us 后发出中止（带在途事务用例；0 = 关闭）
    int    abort_mode = 0;                   // 0 = CTRL.ABORT，1 = CTRL.SOFT_RESET
    int    abort_restart = 1;                // 中止后清零 scratch 并重跑一遍（验证可恢复）
    int    clear_on = 0;
  // ★§104：可选第二窗（+WINDOWS=2）—— 验证 ping-pong 切面语义（不变式 9）
  int    windows  = 1;
    int    roi_ovr  = 32'h003C_00F0;   // +ROI_XY=<hex>：覆盖 ROI_XY（造空窗用例：给一个事件全在外的值）
                    // ★WP1：1 = 开启 IP 侧清零（CLEAR_CTRL.bit0）
    bit    in_flight_seen = 1'b0;            // 发中止时是否确实有在途事务
    bit    fire_seen = 1'b0;                 // 是否捕获到 abort_fire 单拍脉冲
    // ★热点剔除：+HOT_EN=1 打开，+HOT0=<hex> 指定坏点 {y,x}（默认 y=95,x=65，与上板 case_3 一致）
    //   目的：复现"连续窗（不软复位）+ HOT 过滤 ⇒ pend_v 不归零 ⇒ T_EVT 卡死"
    int          hot_on  = 0;
    logic [31:0] hot0_xy = 32'h005F_0041;
    void'($value$plusargs("HOT_EN=%d", hot_on));
    void'($value$plusargs("HOT0=%h",   hot0_xy));
    void'($value$plusargs("GOLDEN_DIR=%s", golden_dir));
    void'($value$plusargs("MAX_CYCLES=%d", max_cycles));
    void'($value$plusargs("LDR_FRAME=%s", ldr_frame));
    void'($value$plusargs("REAL_QUANT=%s", real_quant));
    void'($value$plusargs("WD_CYCLES=%d", wd_cycles));
    void'($value$plusargs("ABORT_US=%d", abort_us));
    void'($value$plusargs("ABORT_MODE=%d", abort_mode));
    void'($value$plusargs("ABORT_RESTART=%d", abort_restart));
    // ★WP1：+CLEAR=1 → 写 CLEAR_CTRL，让 IP 在窗口开始时**自己清 scratch**（替代 PS 侧 72 ms 清零）
    //   判据：三份输出仍逐字节一致（清零后重新累加 ⇒ 结果不变）+ STATUS.bit6 + 清零拍数
    void'($value$plusargs("CLEAR=%d", clear_on));
  void'($value$plusargs("WINDOWS=%d", windows));
    void'($value$plusargs("ROI_XY=%h", roi_ovr));
    $display("=== tb_efhi_preprocess ===  golden=%s  max_cycles=%0d  ldr_frame=%s",
             golden_dir, max_cycles, ldr_frame);
    if (abort_us > 0) begin
      $display("[tb] ABORT cfg: abort at %0d us, mode=%s, restart=%0d",
               abort_us, abort_mode ? "SOFT_RESET(bit3)" : "ABORT(bit1)", abort_restart);
      abort_dbg = 1'b1;
    end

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

    // ---- 1c) 量化阶段真实数据用例（+REAL_QUANT=<dir>）：预置 scratch，并让事件阶段空跑
    //     · T_EVT 以 rec_count=0 空跑（total_beats=2，读到全 0 记录 -> 坐标 (0,0) 越 ROI 被 drop_roi 丢弃）
    //     · IP 自己扫出 absmax（=2^20）后量化 -> 验证 T_SCANQUANT 的除法/舍入/打包数值路径
    //     · 数据来自交付包 dataset/val/event/**/000N.npy（tools/gen_real_quant_case.py 生成）
    if (real_quant != "") begin
      n = 0;
      fd = $fopen($sformatf("%s/%s_voxel_int32_hwc.bin", real_quant, ldr_frame), "rb");
      if (fd == 0) begin
        $display("[tb] ERROR: %s/%s_voxel_int32_hwc.bin not found", real_quant, ldr_frame);
        $finish;
      end
      forever begin
        i = $fread(io_chunk, fd);
        if (i <= 0) break;
        // ★§101：native 下 scratch 在 u_mig_model（独立数组），**不能**再往 TB 的 mem[] 写
        //   （否则 0..9.6MB 会覆盖 APS@64K / EVENT_OUT@4M / LDR_OUT@6.5M）
`ifndef NATIVE_SIM
        for (int k = 0; k < i; k++) mem[SCRATCH_A_BASE[25:0] + n + k] = io_chunk[k];
`endif
        n += i;
      end
      $fclose(fd);
      nrec = 0;                              // 事件阶段空跑，不污染预置的 scratch
      $display("[tb] REAL_QUANT: scratch preset %0d bytes (%s/%s_voxel_int32_hwc.bin), nrec=0",
               n, real_quant, ldr_frame);
    end

    // ---- 2) t0 = min(t)（与 gen_golden.py 一致）
    // ---- v2 全帧口径（PS 给**全帧**基址 + 全帧 REC_COUNT）⇒ 窗由 (WIN_IDX, T) 指定 ✓
    //   t_end = 帧首 ts + (WIN_IDX+1)*T      （WIN_IDX=0 ⇒ 帧内第 1 个 10ms 窗 ✓）
    //   IP 侧自行二分定位 [t_end−T, t_end) ✓（无需 PS 给窗起点/切片 ✗）
    win_idx = 0;
    void'($value$plusargs("WIN_IDX=%d", win_idx));
    tmin = rec_t(0);
    for (i = 1; i < nrec; i++) if (rec_t(i) < tmin) tmin = rec_t(i);
    t_end = tmin + 64'(win_idx + 1) * 64'd10000;
    $display("[tb] 全帧 %0d 条 · 帧首 ts = %0d · WIN_IDX = %0d ⇒ t_end = %0d（窗 [%0d, %0d)）",
             nrec, tmin, win_idx, t_end, t_end - 64'd10000, t_end);

    // ---- 3) 配置（单引擎串行模式先跑通）
    axi_lite_write(`REG_WINDOW_ID,        32'h1);
    // v2 语义：PS 给不出 t0 ⇒ 寄存器承载窗**终点** t_end（= aps_ts_end）✓；t0 = t_end − T 由 IP 自算 ✓
    axi_lite_write(`REG_WINDOW_END_LO,  t_end & 64'h0000_0000_FFFF_FFFF);
    axi_lite_write(`REG_WINDOW_END_HI,  t_end >> 32);
    if (tb_win_center) begin
      axi_lite_write(`REG_EXP_END_LO, tb_exp_end[31:0]);
      axi_lite_write(`REG_EXP_END_HI, tb_exp_end[63:32]);
      axi_lite_write(`REG_FRAME_SPAN, 32'd33931);
      $display("[tb] WIN_CENTER: EXP_END=%0d FRAME_SPAN=33931", tb_exp_end);
    end
    axi_lite_write(`REG_WINDOW_US,        32'd10000);
    // REAL_QUANT：EVT_ADDR 指向 DDR 空洞（全 0）-> 记录坐标 (0,0) 越 ROI 被 drop_roi 丢弃，
    // 不推进引擎、不污染预置的 scratch；rec_count 给正常值以保证 evt_reader 正常走完 S_STREAM。
    if (real_quant != "") begin
      axi_lite_write(`REG_EVT_ADDR_LO, 32'h007F_0000);
      axi_lite_write(`REG_EVT_ADDR_HI, 32'h0);
      axi_lite_write(`REG_REC_COUNT,   32'd16);
    end else begin
      axi_lite_write(`REG_EVT_ADDR_LO,      EVT_BASE[31:0]);
      axi_lite_write(`REG_EVT_ADDR_HI,      EVT_BASE[63:32]);
  `ifdef TB_LDRONLY
    // LDR-only 探针：0 事件 ⇒ T_EVT 空跑、不写 scratch（历史用途 ✓）
    //   注意：**仅**在 TB_LDRONLY 下生效；TB_APS4K 单独定义时应正常跑事件 ✓
    axi_lite_write(`REG_REC_COUNT,        32'd0);
`else
    axi_lite_write(`REG_REC_COUNT,        32'(nrec));
`endif
    end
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
    axi_lite_write(`REG_ROI_XY,           roi_ovr[31:0]);   // 默认 y0=60, x0=240；+ROI_XY=<hex> 可覆盖
`ifdef TB_APS4K
    // v2：APS 为 4K（3840×2160 BGR888）⇒ stride = 3840*3 = 11520 ✓（LDR 走 resize3x3 ✓）
    axi_lite_write(`REG_APS_STRIDE,       32'd11520);
`endif
    axi_lite_write(`REG_NUM_ENGINES,      32'd4);           // 4 引擎（区带分片并行）
    axi_lite_write(`REG_WATCHDOG_CYCLES,  wd_cycles);       // 看门狗阈值（0 = 禁用）
    $display("[tb] WD_CYCLES = %0d", wd_cycles);
`ifdef TB_TINY
    axi_lite_write(`REG_FLAGS,            32'h02);          // tiny 模式：仅 bit5 INPUT_BGR（不跑 LDR）
`else
    if (real_quant != "")
      axi_lite_write(`REG_FLAGS,          32'h08);          // REAL_QUANT：bit3 LEGACY_ROUND（对齐交付方口径），不跑 LDR
    else
      axi_lite_write(`REG_FLAGS,          32'h22);          // bit1 LDR_ENABLE + bit5 INPUT_BGR；tie_even
`endif

`ifdef TB_APS4K
    // v2 4K 端到端：在后写覆盖 FLAGS，置 bit2 RESIZE3X3（APS 4K→720P 3×3 面积平均 ✓）
    axi_lite_write(`REG_FLAGS,          32'h26);
    if (tb_win_center) axi_lite_write(`REG_FLAGS, 32'h66);   // + WIN_CENTER
`endif
    // ---- ★热点剔除配置（+HOT_EN=1 时写 HOT0~3 + HOT_EN）
    if (hot_on != 0) begin
      axi_lite_write(`REG_HOT0, hot0_xy);
      axi_lite_write(`REG_HOT1, 32'hFFFF_FFFF);
      axi_lite_write(`REG_HOT2, 32'hFFFF_FFFF);
      axi_lite_write(`REG_HOT3, 32'hFFFF_FFFF);
      axi_lite_write(`REG_HOT_EN, 32'h1);
      axi_lite_read(`REG_HOT_EN, rd);
      $display("[tb] HOT_EN=1  HOT0=%h (y=%0d,x=%0d)  readback=%h",
               hot0_xy, hot0_xy[31:16], hot0_xy[15:0], rd);
    end
    // ---- 4) ABI 校验
    axi_lite_read(`REG_ID, rd);
    if (rd !== `EFHI_ABI) begin
      $display("[tb] ERROR: ABI mismatch: %h", rd);
      $finish;
    end
    $display("[tb] ABI OK: %h", rd);

    // ---- ★WP1：使能 IP 侧清零（**必须在 START 之前**，否则第一拍已进入 T_EVT）----
    if (clear_on) begin
      axi_lite_write(`REG_CLEAR_CTRL, 32'd1);     // bit0 EN
      axi_lite_read(`REG_CLEAR_CTRL, rd);
      $display("[tb] CLEAR_CTRL=1 (IP clears scratch at window start)  readback=%h clear_en=%b", rd, dut.clear_en);
    end
    // ---- 5) START（bit0=START, bit2=IRQ_EN）
    axi_lite_write(`REG_CTRL, 32'h5);
    $display("[tb] START issued @%0t  (phase: event read + accumulate)", $time);

    // ---- 5b) 带在途事务的中止用例（+ABORT_US=<n>，单位 us；0 = 关闭）
    //   验证三件事：
    //     ① 优雅排空：abort_fire 那一刻「主口在途 / 引擎忙 / 待完成 RMW」必须全部归零（不截断在途 burst）
    //     ② 中止后回 IDLE、STATUS 的 PAIR_READY 位为 0（st_status 被 dp_reset_n 清 0）、ERROR_CODE 不变
    //     ③ 可恢复：清零 scratch A 面后重跑，结果仍与 golden 逐字节一致（+ABORT_RESTART=1）
    //   注：+ABORT_RESTART=0 仅作诊断，后续逐字节比对将不通过（scratch 残留部分累加）。
    if (abort_us > 0) begin
      repeat (abort_us * 100) @(posedge clk);              // ① 先走到指定时刻（1 us = 100 拍）
      for (int g = 0; g < 2000; g++) begin                 // ② 等到确实有在途事务（用例强度）
        @(posedge clk);
        if (dut.mux_outstanding != 32'd0 || dut.m_axi_ev_arvalid === 1'b1 || dut.m_axi_awvalid === 1'b1) break;
      end
      in_flight_seen = (dut.mux_outstanding != 32'd0) || (dut.m_axi_ev_arvalid === 1'b1) || (dut.m_axi_awvalid === 1'b1);
      $display("[tb] ABORT: issue %s @%0t  tstate=%0d mux_outstanding=%0d eng_idle=%b pend_v=%b arvalid=%b awvalid=%b in_flight=%b",
               abort_mode ? "SOFT_RESET" : "ABORT", $time, dut.tstate, dut.mux_outstanding,
               dut.eng_idle, dut.pend_v, dut.m_axi_ev_arvalid, dut.m_axi_awvalid, in_flight_seen);
      if (!in_flight_seen) $display("[tb] WARN: no in-flight transaction captured at abort (weaker case)");

      // ③ 先挂脉冲监视器，再发中止 —— abort_fire 只有 1 拍，写完成后再等会错过
      fire_seen = 1'b0;
      fork
        begin : watch_fire
          wait (dut.abort_fire === 1'b1);
          fire_seen = 1'b1;
          if (fire_seen) begin end
          $display("[tb] DRAIN: abort_fire @%0t  tstate=%0d mux_outstanding=%0d eng_idle=%b pend_v=%b",
                   $time, dut.tstate, dut.mux_outstanding, dut.eng_idle, dut.pend_v);
          if (dut.mux_outstanding == 32'd0 && dut.eng_idle === 4'hF && dut.pend_v === 1'b0)
            $display("[tb] DRAIN check PASS (outstanding/engines/pending all zeroed before datapath reset)");
          else
            $display("[tb] ERROR: DRAIN condition not met");
        end
      join_none

      axi_lite_write(`REG_CTRL, abort_mode ? 32'h8 : 32'h2);

      fork                                                 // 等脉冲被捕获（100 us 上限）
        begin wait (fire_seen === 1'b1); end
        begin : fire_to
          repeat (10_000) @(posedge clk);
          $display("[tb] ERROR: abort_fire not seen within 100 us");
        end
      join_any
      disable fork;

      fork
        begin : back_idle
          wait (dut.tstate === 3'd0);
          $display("[tb] ABORT: back to IDLE @%0t  pingpong=%b scratch_cur=%h",
                   $time, dut.pingpong, dut.scratch_cur);
        end
        begin : idle_to
          repeat (10_000) @(posedge clk);
          $display("[tb] ERROR: not back to IDLE within 100 us after abort");
        end
      join_any
      disable fork;

      axi_lite_read(`REG_STATUS, rd);
      $display("[tb] ABORT: STATUS = %h (PAIR_READY must be 0)", rd);
      if ((rd & 32'h8) !== 32'h0) $display("[tb] ERROR: PAIR_READY still set after abort");

      if (abort_restart) begin
        // ★§101：同上 —— native 下 scratch 清零改由 IP 的 CLEAR 负责（clear_en=0 时不清），
    //   这里不能再写 TB 的 mem[]（会覆盖 APS / 输出区）。
`ifndef NATIVE_SIM
    for (int k = 0; k < 9_600_000; k++) mem[SCRATCH_A_BASE[25:0] + k] = 8'h00;
`endif
        $display("[tb] ABORT: scratch A zeroed, restart START @%0t", $time);
        axi_lite_write(`REG_IRQ_STATUS, 32'h7);
        axi_lite_write(`REG_CTRL, 32'h5);
        // 重启自检：IP 必须离开 IDLE，否则"可恢复"结论不成立
        fork
          begin wait (dut.tstate !== 3'd0);
                $display("[tb] restart: IP started, tstate=%0d @%0t", dut.tstate, $time); end
          begin : rs_to
            repeat (5000) @(posedge clk);
            $display("[tb] ERROR: IP not started after restart (still IDLE; tstate=%0d busy=%b start_pulse=%b)",
                     dut.tstate, dut.busy, dut.start_pulse);
          end
        join_any
        disable fork;
      end
    end

    // （吞吐基线打点在模块级 always 中完成，见文件顶部 perf_c* 变量）

    fork
      begin : wait_done
        // ★§55：必须等**真正的 T_DONE**，不能只等 irq。
    //   irq = irq_en & |{(tstate==T_DONE), (error_code!=0), wd_timeout}
    //   ⇒ 一旦 ERROR_CODE!=0（native 实测 =3 bus_ovf）irq 就提前拉高，
    //     TB 会在 tstate=2(T_SCANQUANT) 时就放行去比对 ⇒ 误判"SCAN 卡死"。
    //   实测：scan_ack 发生在 @50069745000，而 E2E 比对 @50069805000 —— 相隔仅 6 拍。
    // ★只等 T_DONE（不能夹带 irq：irq_en=0 时 irq 永不拉高 ⇒ AXI base 会 timeout）。
    //   历史：曾写成 (irq && tstate==T_DONE)，导致 AXI base 从 PASS 退化为 timeout 而未被发现。
    wait ((dut.tstate === 3'd4) || (abort_us > 0 && abort_restart == 0));

    // ★§104：可选第二窗（+WINDOWS=2）—— 验证 ping-pong 切面
    //   判据：① pingpong 由 0 翻到 1；② scratch_cur 从 A 面变到 B 面；
    //         ③ A 面指纹在窗 1 完成后**不变**（不变式 9：上一窗结果不被破坏）。
    if (windows >= 2) begin
      logic [255:0] a_fp0;
      // ★§138【按 §105.2 的既有结论修复】窗0 的比对必须等**回到 IDLE**（真正排空）之后再做。
      //   原实现在 `wait(tstate===T_DONE)` 下一拍就比对，而 SCAN/QUANT 的写此时可能仍在途
      //   （`drain_ok` 是 T_DRAIN 内部判据，刚到 T_DONE 那一拍并不保证写已落地）
      //   ⇒ win0_voxel 报 MISMATCH 3795058（39.5%），方向为"金标 0、实际有值"= 写还在补。
      //   证据（§105.2 已记录）：同一块 A 面在窗1 结束后比对 → byte-exact PASS
      //   ⇒ 数据本身是对的，只是比对太早。此处把比对整体挪到回 IDLE 之后。
      $display("[tb] WIN0 done @%0t pingpong=%b scratch_cur=%h",
               $time, dut.pingpong, dut.scratch_cur);
      // 等回 IDLE（切面已在 T_DRAIN 后完成、写已落地），再比对 + 发第二窗
      fork
        begin wait (dut.tstate === 3'd0); end
        begin repeat (500_000) @(posedge clk);
              $display("[tb] ERROR: win0 not back to IDLE"); end
      join_any
      disable fork;
      // ★★§139【根因】`compare_file` 的读源靠 tag 前缀判断：
      //     u_ui = use_ui || ((tag.substr(0,4) == "voxel"))
      //   tag 叫 "win0_voxel" 时前 4 字符是 "win0" ≠ "voxel" ⇒ u_ui=0
      //   ⇒ 读的是 **TB 的 mem[]**（native 下 SC 写的是 u_mig_model，mem[] 里是垃圾/残留）
      //   ⇒ win0_voxel 一直报 MISMATCH 3795058（固定值，因 mem[] 内容确定）
      //   而 "voxel_q12" 前缀匹配 ⇒ 读 u_mig_model（正确）⇒ PASS
      //   ⇒ 三者"矛盾"（win0_voxel FAIL / voxel_q12 PASS / PINGPONG OK）全部由此解释。
      //   修法：显式传 use_ui=1，不再依赖 tag 命名。
      repeat (2000) @(posedge clk);
      compare_file({golden_dir, "/voxel_q12_hwc.bin"},  SCRATCH_A_BASE, 9_600_000, "win0_voxel", 1'b1);
      compare_file({golden_dir, "/event_int8_hwc.bin"}, EVENT_OUT_BASE, 2_400_000, "win0_event");
      compare_file($sformatf("%s/ldr_golden_%s.bin", golden_dir, ldr_frame), LDR_OUT_BASE, 1_440_000, "win0_ldr");
      a_fp0 = region_xor(SCRATCH_A_BASE, 4096);
      $display("[tb] WIN1 START @%0t pingpong=%b scratch_cur=%h (expect B 面)",
               $time, dut.pingpong, dut.scratch_cur);
      axi_lite_write(`REG_IRQ_STATUS, 32'h7);
      axi_lite_write(`REG_CTRL, 32'h5);
      wait (dut.tstate === 3'd4);
      $display("[tb] WIN1 done @%0t pingpong=%b scratch_cur=%h A_fp=%h (A 面必须与 WIN0 相同)",
               $time, dut.pingpong, dut.scratch_cur, region_xor(SCRATCH_A_BASE, 4096));
      if (region_xor(SCRATCH_A_BASE, 4096) !== a_fp0)
        $display("[tb] ERROR: ping-pong 违规 —— A 面被窗 1 破坏（不变式 9）");
      else
        $display("[tb] PINGPONG OK: A 面未被窗 1 破坏");
    end
        if (irq === 1'b1)
          $display("[tb] done irq @%0t  (phase: scan/quantize/writeback done)", $time);
        else
          $display("[tb] NO-IRQ: no restart (+ABORT_RESTART=0), skip completion wait @%0t", $time);
        $display("[tb] ARC: ar_n=%0d ar_ev=%0d ar_scan=%0d ar_aps=%0d b_scan=%0d b_ev=%0d b_aps=%0d",
                 tb_ar_n, tb_ar_ev, tb_ar_scan, tb_ar_aps, tb_b_scan, tb_b_ev, tb_b_aps);
        $display("[tb] ARC2: req_scan=%0d arlen_sum=%0d ar_full=%0d ar_short=%0d",
                 tb_req_scan, tb_arlen_sum, tb_ar_full, tb_ar_short);
        $display("[tb] ARC3: b_quant=%0d (expect 300000)", tb_b_quant);
        $display("[tb] ARC5: beats_bad=%0d (hi=%0d lo=%0d)", tb_beats_bad, tb_beats_hi, tb_beats_lo);
        $display("[tb] ARC6: scan_stall=%0d", tb_scan_stall);
        $display("[tb] ARCH: scan_entries=%0d quant_entries=%0d start=%0d (应各 1)",
                 tb_scan_entries, tb_quant_entries, tb_start_n);
        $display("[tb] ARCG: scan_tail  -3: %08x/%0d  -2: %08x/%0d  -1: %08x/%0d  same_burst=%0d",
                 tb_h_a2, tb_h_l2, tb_h_a1, tb_h_l1, tb_h_a0, tb_h_l0, tb_same_burst);
        $display("[tb] ARCF: rem_max=%0d first_big=%0d (应 300000)", tb_rem_max, tb_rem_first);
        $display("[tb] ARCE: S_SCAN %0d 段/%0d 拍 | S_QUANT %0d 段/%0d 拍 | 其他 %0d 段/%0d 拍",
                 tb_seg_scan_n, tb_seg_scan_bt, tb_seg_quant_n, tb_seg_quant_bt, tb_seg_over_n, tb_seg_over_bt);
        $display("[tb] ARCD: over_seg=%0d (first %0d beats vs rem %0d) seg_n=%0d seg_sum=%0d",
                 tb_over_seg, tb_over_seg0, tb_over_rem0, tb_seg_n, tb_seg_sum);
        $display("[tb] ARCC: end_over=%0d beats=%0d (start-in-range, end past scratch)",
                 tb_end_over, tb_end_over_bt);
        $display("[tb] ARC8: seq_bad=%0d (first: addr=%08x expect=%08x)",
                 tb_seq_bad, tb_seq_bad0, tb_seq_exp0);
        $display("[tb] ARCB: ar_beyond=%0d max_off=%0dK over_off=%0dK",
                 tb_ar_beyond, tb_max_off >> 10, tb_over_off >> 10);
        $display("[tb] ARC9: rem=%0d act=%0d ifq=%0d arlen=%0d rd_st=%0d kind=%0d",
                 tb_dbg_rem, tb_dbg_act, tb_dbg_ifq, tb_dbg_len, tb_dbg_st, tb_dbg_kind);
        $display("[tb] ARC7: push_scan=%0d push_beats=%0d (expect 18750 / 600000)",
                 tb_push_scan, tb_push_beats);
        $display("[tb] ARC4: ar_beyond=%0d ar_dup=%0d ar_off_grid=%0d",
                 tb_ar_beyond, tb_ar_dup, tb_ar_off);
        $display("[tb] dbg@done: dbg0=%h dbg2=%h dbg3(rd_cnt)=%0d dbg4(iss_cnt=%0d ifq=%0d wrfifo=%0d)",
                 dut.dbg_state, dut.dbg2_state, dut.dbg3_state,
                 (dut.dbg4_state & 32'hFFFF), ((dut.dbg4_state >> 16) & 32'hF),
                 ((dut.dbg4_state >> 20) & 32'h1F));
        // ★ 结案判据：量化器实际写笔数 / 其中数据全 0 的笔数（仿真应 75000 / 0）
        $display("[tb] probeABSWR: abs_wr_n=%0d (expect 75000)  overwrite_now=%0d",
                 abs_wr_n, abs_ovw_n);
        $display("[tb] probeMUXWR: aw_hs=%0d b_hs=%0d (diff=%0d)  wr_fifo_peak=%0d  full_cycles=%0d",
                 mux_aw_n, mux_b_n, mux_aw_n - mux_b_n, wf_peak, wf_full_cyc);
        $display("[tb] probeOWNER: push=%0d pop=%0d diff=%0d  peak=%0d  full_cycles=%0d",
                 ow_push, ow_pop, ow_push - ow_pop, ow_peak, ow_full_cyc);
        $display("[tb] probeDUTY: req_cyc=%0d gnt_cyc=%0d both=%0d req_rise=%0d (groups expect 75000)",
                 req_cyc, gnt_cyc, both_cyc, req_rise);
      end
      begin : timeout
        repeat (max_cycles) @(posedge clk);
        $display("[tb] ERROR: timeout (%0d cycles)", max_cycles);
        $display("[tb] probe: ev_rd_req=%b mux_arvalid=%b mux_st=%0d evt_state=%0d beat_cnt=%0d accepted=%0d",
                 dut.ev_rd_req, dut.m_axi_ev_arvalid, dut.u_axi_mux.rd_kind_q, dut.u_evt_reader.state,
                 dut.u_evt_reader.beat_cnt, dut.accepted);
        // ★§79.4：关键数值 —— st_beats 与 beat_cnt 的差距决定"是没收完还是期望太短"
        $display("[tb] probeEV: st_beats=%0d ev_rd_beats=%0d beats_left=%0d beat_buf_v=%b ev_ready=%b ev_cnt=%0d | rd_rem_q=%0d rd_kind=%0d",
                 dut.u_evt_reader.st_beats, dut.ev_rd_beats, dut.u_evt_reader.beats_left,
                 dut.u_evt_reader.beat_buf_v, dut.ev_ready, dut.u_axi_mux.ev_cnt,
                 dut.u_axi_mux.rd_rem_q, dut.u_axi_mux.rd_kind_q);
        $display("[tb] probeA: araddr=%h arlen=%0d arv=%b arr=%b | awv=%b awr=%b wv=%b wr=%b bv=%b br=%b | rv=%b rr=%b",
                    dut.m_axi_ev_araddr, dut.m_axi_ev_arlen, dut.m_axi_ev_arvalid, dut.m_axi_ev_arready,
                    dut.m_axi_awvalid, dut.m_axi_awready, dut.m_axi_wvalid, dut.m_axi_wready,
                    dut.m_axi_bvalid, dut.m_axi_bready, dut.m_axi_ev_rvalid, dut.m_axi_ev_rready);
           $display("[tb] probeC: ui_st=%0d is_sc=%b ph=%b req=%b ack=%b rdy=%b cmt=%b sc_busy=%b sc_rdv=%b sc_wp=%b snap=%b ifq=%0d",
                    dut.u_axi_mux.ui_st, dut.u_axi_mux.ui_is_sc, dut.u_axi_mux.ui_ph,
                    dut.u_axi_mux.ui_wr_req, dut.u_axi_mux.ui_wr_ack, dut.u_axi_mux.ui_wr_ready,
                    dut.u_axi_mux.ui_wr_commit, dut.u_axi_mux.sc_busy, dut.u_axi_mux.sc_rd_val,
                    dut.u_axi_mux.sc_wr_pending, dut.u_axi_mux.sc_snap_v, dut.u_axi_mux.ifq_cnt);
           $display("[tb] probeOUT: src_q=%0d src_nxt=%0d gap=%b sw=%b | clr_req=%b ldr_req=%b abs_req=%b | mux_req=%b gnt=%b done=%b | owner_cnt=%0d | clr_beats=%0d clr_zero=%b clr_addr=%h",
                    dut.out_src_q, dut.out_src_nxt, dut.out_gap, dut.out_sw,
                    dut.clr_wr_req, dut.ldr_wr_req, dut.abs_wr_req,
                    dut.mux_out_req, dut.mux_out_gnt, dut.mux_out_done,
                    dut.owner_cnt, dut.clr_wr_beats, dut.clr_wr_zero, dut.clr_wr_addr);
           $display("[tb] probeSC: sc_req=%b seen=%b rd_act=%b beat=%b | ui_rd_req=%b ack=%b valid=%b | rd_st=%0d ar_src=%0d | sc_addr_q=%h",
                    dut.u_axi_mux.sc_req, dut.u_axi_mux.sc_req_seen, dut.u_axi_mux.sc_rd_active,
                    dut.u_axi_mux.sc_rd_beat, dut.u_axi_mux.ui_rd_req, dut.u_axi_mux.ui_rd_ack,
                    dut.u_axi_mux.ui_rd_valid, dut.u_axi_mux.rd_st, dut.u_axi_mux.ar_src_q,
                    dut.u_axi_mux.sc_addr_q);
           // ★第 31 笔卡死现场（台账 §42）：区分"读没被受理" vs "数据来了但捕获条件不满足"
           $display("[tb] probeSC2: sc_busy=%b sc_rd_val=%b sc_wr_pending=%b sc_snap_v=%b | sc_rd_addr_q=%h sc_2beat=%b | ui_sc_act=%b | rd_active=%b rd_rem_q=%0d rd_kind=%0d",
                    dut.u_axi_mux.sc_busy, dut.u_axi_mux.sc_rd_val, dut.u_axi_mux.sc_wr_pending,
                    dut.u_axi_mux.sc_snap_v, dut.u_axi_mux.sc_rd_addr_q, dut.u_axi_mux.sc_2beat_ok,
                    dut.u_axi_mux.ui_sc_act, dut.u_axi_mux.rd_active, dut.u_axi_mux.rd_rem_q,
                    dut.u_axi_mux.rd_kind_q);
           $display("[tb] probeSC3: eng_req_cnt=%0d sc_gnt_cnt=%0d | scq_full=%b | ldr_req=%b abs_req=%b clr_req=%b",
                    dut.u_axi_mux.sc_req, dut.mux_out_gnt, dut.u_axi_mux.sc_busy,
                    dut.ldr_wr_req, dut.abs_wr_req, dut.clr_wr_req);
           // ★§87：absmax_quant 内部排空状态（native 下 T_SCANQUANT 卡住时用）
        $display("[tb] probeABS: state=%0d rd_cnt=%0d total=%0d | rd_pend=%b rq_out=%0d rb_cnt=%0d rb_v=%b q_vld=%b sub=%0d | wr_pend=%b wq_empty=%b iss=%0d",
                 dut.u_absmax_quant.state, dut.u_absmax_quant.rd_cnt, dut.u_absmax_quant.total_beats,
                 dut.u_absmax_quant.rd_pending, dut.u_absmax_quant.rq_out, dut.u_absmax_quant.rb_cnt,
                 dut.u_absmax_quant.rb_v, dut.u_absmax_quant.q_vld, dut.u_absmax_quant.sub_beat,
                 dut.u_absmax_quant.wr_pending, dut.u_absmax_quant.wq_empty, dut.u_absmax_quant.iss_cnt);
        // ★§88：S_QUANT 发读门控的现场（卡在 64 拍时看这一行）
`ifdef NATIVE_SIM
        $display("[tb] probeSQ: req_wait_low=%b req_hold=%b rd_ack=%b rd_pend=%b rq_out=%0d iss=%0d wq_hold=%b || ui: rd_st=%0d rd_act=%b seen=%b sc_busy=%b ifq=%0d",
                 dut.u_absmax_quant.req_wait_low, dut.u_absmax_quant.req_hold,
                 dut.u_absmax_quant.rd_ack, dut.u_absmax_quant.rd_pending,
                 dut.u_absmax_quant.rq_out, dut.u_absmax_quant.iss_cnt,
                 dut.u_absmax_quant.wq_hold,
                 dut.g_ui_chan.u_mux_ui.rd_st, dut.g_ui_chan.u_mux_ui.rd_active,
                 dut.g_ui_chan.u_mux_ui.scan_req_seen, dut.g_ui_chan.u_mux_ui.sc_busy,
                 dut.g_ui_chan.u_mux_ui.ifq_cnt);
`endif
        $display("[tb] probe2: tstate=%0d ev_done_w=%b | eng0 busy=%b req=%b gnt=%b rdone=%b wrdone=%b cnt=%0d | pend_v=%b pend_eng=%0d sc_gnt=%b acc_done=%b scan_busy=%b qdone=%b",
                 dut.tstate, dut.ev_done_w,
                 dut.g_eng[0].u_eng.busy_q, dut.g_eng[0].u_eng.rmw_req, dut.eng_rmw_gnt[0],
                 dut.eng_rmw_done[0], dut.eng_wr_done[0], dut.g_eng[0].u_eng.acc_counted,
                 dut.pend_v, dut.pend_eng, dut.sc_gnt, dut.acc_done, dut.quant_busy, dut.quant_done_p);
        $display("[tb] probe3: ev_ready=%b q_lane_valid=%b ev_valid=%b rd_ready=%b buf_v=%b out_phase=%b in_win=%b in_roi=%b | mux kind=%0d rem=%0d rd_active=%b rready=%b",
                 dut.ev_ready, dut.q_lane_valid, dut.ev_valid, dut.ev_rd_ready,
                 dut.u_evt_reader.beat_buf_v, dut.u_evt_reader.out_phase,
                 dut.u_evt_reader.in_win, dut.u_evt_reader.in_roi,
                 dut.u_axi_mux.rd_kind_q, dut.u_axi_mux.rd_rem_q, dut.u_axi_mux.rd_active, dut.m_axi_ev_rready);
        $display("[tb] probe4: r_active=%b r_cnt=%0d r_addr=%h | arvalid=%b arready=%b rvalid=%b rready=%b rlast=%b",
                 u_ddr_ev.r_active, u_ddr_ev.r_cnt, u_ddr_ev.r_addr, m_ev_arvalid, m_ev_arready, m_ev_rvalid, m_ev_rready, m_ev_rlast);
        $display("[tb] probe5: ldr state=%0d row=%0d rbeat=%0d wbeat=%0d rd_hold=%b wr_req=%b | n_ar=%0d n_r=%0d",
                 dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.wbeat,
                 dut.u_ldr.rd_hold, dut.u_ldr.wr_req, u_ddr_ev.n_ar, u_ddr_ev.n_r);
        $display("[tb] probe6: ddr 错误计数=%0d 4KB=%0d WLEN=%0d",
                 u_ddr_ev.err_cnt, u_ddr_ev.pc_4kb, u_ddr_ev.pc_wlen);
        $display("[tb] probe7: abs state=%0d req_hold=%b rd_pending=%b wr_pending=%b rd_cnt=%0d | mux rd_addr_q=%h",
                 dut.u_absmax_quant.state, dut.u_absmax_quant.req_hold, dut.u_absmax_quant.rd_pending,
                 dut.u_absmax_quant.wr_pending, dut.u_absmax_quant.rd_cnt, dut.u_axi_mux.rd_addr_q);
        $display("[tb] probe9(mux): rd_st=%0d arvalid=%b rready=%b ev_cnt=%0d sc_rd_active=%b | sc_req=%b seen=%b busy=%b wr_pending=%b | wr_st=%0d fifo_cnt=%0d empty=%b",
                 dut.u_axi_mux.rd_st, dut.u_axi_mux.m_axi_arvalid, dut.u_axi_mux.m_axi_rready,
                 dut.u_axi_mux.ev_cnt, dut.u_axi_mux.sc_rd_active,
                 dut.u_axi_mux.sc_req, dut.u_axi_mux.sc_req_seen, dut.u_axi_mux.sc_busy, dut.u_axi_mux.sc_wr_pending,
                 dut.u_axi_mux.wr_st, dut.u_axi_mux.wr_fifo_cnt, dut.u_axi_mux.wr_empty);
        $display("[tb] probe10: cnt sc_gnt=%0d sc_rd_val=%0d sc_done=%0d aw_hs=%0d b_hs=%0d out_done=%0d | pc_err=%0d",
                 c_sc_gnt, c_sc_rdval, c_sc_done, c_aw_hs, c_b_hs, c_out_done, pc_err);
        $display("[tb] probe11(fifo): push=%0d pop=%0d orphan_b=%0d | wp=%0d rp=%0d cnt=%0d",
                 c_push, c_pop, c_orphan, dut.u_axi_mux.wr_fifo_wp, dut.u_axi_mux.wr_fifo_rp, dut.u_axi_mux.wr_fifo_cnt);
        $display("[tb] probe12(ddr从设备): pipe=%0d depth=%0d awq_cnt=%0d wpend=%0d bq_cnt=%0d n_aw=%0d | awready=%b wready=%b bvalid=%b",
                 int'(u_ddr_ev.pipe_en), u_ddr_ev.q_depth, u_ddr_ev.awq_cnt, u_ddr_ev.wpend_cnt,
                 u_ddr_ev.bq_cnt, u_ddr_ev.n_aw, m_out_awready, m_out_wready, m_out_bvalid);
        $display("[tb] probeDBG2: dbg0=%h dbg2=%h | abs.state=%0d rq_out=%0d rd_cnt_l=%0d wr_cnt_l=%0d rb_cnt=%0d",
                 dut.dbg_state, dut.dbg2_state,
                 (dut.dbg2_state & 32'h7), ((dut.dbg2_state >> 20) & 32'h3),
                 ((dut.dbg2_state >> 12) & 32'hF), ((dut.dbg2_state >> 16) & 32'hF),
                 ((dut.dbg2_state >> 24) & 32'hF));
        $display("[tb] probeIFQ: ifq cnt=%0d kind=%0d beats=%0d lastreq=%b | rd_active=%b rem=%0d rd_kind=%0d seg_len=%0d rd_st=%0d",
                 dut.u_axi_mux.ifq_cnt, dut.u_axi_mux.ifq_hkind, dut.u_axi_mux.ifq_hbeats,
                 dut.u_axi_mux.ifq_hlast, dut.u_axi_mux.rd_active, dut.u_axi_mux.rd_rem_q,
                 dut.u_axi_mux.rd_kind_q, dut.u_axi_mux.seg_len, dut.u_axi_mux.rd_st);
        $display("[tb] probeAPS: ctx_act=%b rem_q=%0d rd_act=%b rx_rem=%0d last_seg=%b | seg_aps=%0d aps_addr=%h | arv=%b arr=%b",
                dut.u_axi_mux.aps_ctx_active, dut.u_axi_mux.aps_rem_q,
                dut.u_axi_mux.aps_rd_active, dut.u_axi_mux.aps_rx_rem,
                dut.u_axi_mux.aps_last_seg, dut.u_axi_mux.seg_len_aps,
                dut.u_axi_mux.aps_addr_q, dut.m_axi_ev_arvalid, dut.m_axi_ev_arready);
       $display("[tb] probeLDR: state=%0d row=%0d rbeat=%0d rd_hold=%b | rd_valid=%b rd_last=%b | stride=%0d out_w=%0d",
                 dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.rd_hold,
                 dut.u_ldr.rd_valid, dut.u_ldr.rd_last, dut.u_ldr.aps_stride, dut.u_ldr.out_w);
        $display("[tb] probe13(mux写记账): wr_st=%0d wr_fifo_cnt=%0d wr_empty=%b wr_full=%b | aw_hs=%0d b_hs=%0d c_push=%0d c_pop=%0d orphan=%0d",
                 dut.u_axi_mux.wr_st, dut.u_axi_mux.wr_fifo_cnt, dut.u_axi_mux.wr_empty,
                 dut.u_axi_mux.wr_full, dut.u_axi_mux.aw_hs, dut.u_axi_mux.b_hs,
                 c_push, c_pop, c_orphan);
        $display("[tb] probe14(B队列): bq_wp=%0d bq_rp=%0d bq_cnt=%0d cyc=%0d due=%0d bvalid=%b b_lat=%0d",
                 u_ddr_ev.bq_wp, u_ddr_ev.bq_rp, u_ddr_ev.bq_cnt, u_ddr_ev.cyc,
                 u_ddr_ev.bq_due[u_ddr_ev.bq_rp], m_out_bvalid, u_ddr_ev.b_lat);
        $display("[tb] probe15(arready): arready=%b arvalid=%b | r_active=%b r_wait=%0d arq_cnt=%0d ar_pend=%b ar_gap_r=%b r_cnt=%0d r_addr=%h",
                 m_ev_arready, m_ev_arvalid, u_ddr_ev.r_active, u_ddr_ev.r_wait,
                 u_ddr_ev.arq_cnt, u_ddr_ev.ar_pend, u_ddr_ev.ar_gap_r, u_ddr_ev.r_cnt, u_ddr_ev.r_addr);
        $display("[tb] probeIFQ2: ifq_cnt=%0d hkind=%0d hbeats=%0d hlast=%b | rd_rem_q=%0d seg_len=%0d sc_rd_active=%b rd_active=%b rd_addr_q=%h",
                 dut.u_axi_mux.ifq_cnt, dut.u_axi_mux.ifq_hkind, dut.u_axi_mux.ifq_hbeats,
                 dut.u_axi_mux.ifq_hlast, dut.u_axi_mux.rd_rem_q, dut.u_axi_mux.seg_len,
                 dut.u_axi_mux.sc_rd_active, dut.u_axi_mux.rd_active, dut.u_axi_mux.rd_addr_q);
        // ★§65.4：SCAN 上下文期内数据从哪个口回来（timeout 现场直接可见）
        $display("[tb] probeSCANIO: scan_ctx_ui=%0d scan_ctx_axi=%0d | ui_valid=%0d m_ev_rvalid=%0d | scan_req=%0d scan_ack=%0d scan_valid=%0d",
                 c_scan_ui, c_scan_axi, c_ui_valid, c_m_rvalid,
                 c_scan_req, c_scan_ack, c_scan_valid);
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
    // ---- ★WP1：清零判据 ----
    if (clear_on) begin
      logic [31:0] rd2;
      axi_lite_read(`REG_CLEAR_CYCLES, rd2);
      $display("[tb] CLEAR: STATUS.bit6=%b  cycles=%0d (%.3f ms @100MHz)  addr=%h",
               (rd & 32'h40) != 32'h0, rd2, rd2/1.0e5, dut.clr_addr);
      if ((rd & 32'h40) === 32'h0) $display("[tb] ERROR: CLEAR_DONE (STATUS.bit6) not set");
      if (rd2 == 32'd0)           $display("[tb] ERROR: CLEAR_CYCLES == 0 (clear did not run)");
    end
    axi_lite_read(`REG_COMPLETED_WINDOW, rd); $display("[tb] COMPLETED_WINDOW = %0d", rd);
    $display("[tb] probe8: wd_expired=%b wd_timeout=%b watchdog_cycles=%0d tstate=%0d",
             dut.wd_expired, dut.wd_timeout, dut.watchdog_cycles, dut.tstate);
    $display("[tb] PC-ERR = %0d  (AXI protocol check, 0 = CLEAN)", pc_err);
    // 注：调试期的大量内部探针（引擎/仲裁/读链路/scratch 内容统计）已随 M1 收尾移除；
    //     排查问题时可在超时分支（上方 timeout 块）的探针基础上临时恢复。

    void'($value$plusargs("PINGPONG_CHECK=%d", pp_check));

    // ---- 6a) 诊断：第二窗之前先比对 A 面（定位"差异是第一窗引入还是第二窗引入"）
    if (pp_check) begin
      compare_file({golden_dir, "/voxel_q12_hwc.bin"}, SCRATCH_A_BASE, 9_600_000, "voxel_q12_pre");
    end

    // ---- 6b) ping-pong 验证（+PINGPONG_CHECK=1）：同配置重跑第二窗 -> 结果应写入 scratch B
    if (pp_check) begin
      $display("[tb] pingpong: window2 START (expect scratch B) @%0t  pingpong=%b scratch_cur=%h",
               $time, dut.pingpong, dut.scratch_cur);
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

    // ---- 6c) 吞吐基线汇总（阶段 cycle 与等效带宽；中止用例下计数器被两段运行污染 -> 跳过）
    if (abort_us == 0) begin
    $display("[perf] phase cycles @100MHz: evt=%0d scan=%0d ldr=%0d total=%0d",
             perf_c_scan - perf_c_evt, perf_c_ldr - perf_c_scan, perf_c_done - perf_c_ldr,
             perf_c_done - perf_c_evt);
    if (ph_n != 0)
      $display("[perf] evt-phase/event: gap=%0.2f rd=%0.2f merge=%0.2f wr=%0.2f  (sum=%0.2f, n=%0d)",
               real'(ph_gap)/real'(ph_n), real'(ph_rd)/real'(ph_n),
               real'(ph_merge)/real'(ph_n), real'(ph_wr)/real'(ph_n),
               real'(ph_gap+ph_rd+ph_merge+ph_wr)/real'(ph_n), ph_n);
    if (dut.accepted == 0)
      $display("[perf] event : skipped (accepted=0, no events in REAL_QUANT mode; avoid divide-by-zero)");
    else
      $display("[perf] event : %0.3f cycle/evt -> %0.2f MEPS @100MHz (accepted=%0d)",
               real'(perf_c_scan - perf_c_evt) / real'(dut.accepted),
               100.0 * real'(dut.accepted) / real'(perf_c_scan - perf_c_evt), dut.accepted);
    $display("[perf] scanBW: rd 9.6MB + wr 2.4MB in %0d cyc -> %0.2f GB/s (read-only %0.2f)",
             perf_c_ldr - perf_c_scan,
             (12.0 * 1024.0 * 1024.0) / (real'(perf_c_ldr - perf_c_scan) * 10.0),
             (9.6 * 1024.0 * 1024.0) / (real'(perf_c_ldr - perf_c_scan) * 10.0));
    $display("[perf] ldrBW : rd 2.76MB + wr 1.44MB in %0d cyc -> %0.2f GB/s",
             perf_c_done - perf_c_ldr, (4.2 * 1024.0 * 1024.0) / (real'(perf_c_done - perf_c_ldr) * 10.0));
    $display("[perf] write : mux wr_fifo peak occupancy = %0d (>1 => multi-outstanding active)",
             c_fifo_max);
    // ★终局计数（探针原来只挂在 timeout 分支，整机跑完时不触发 ⇒ 拿不到输出写侧证据）
    // ★§90：SC 通路活跃度 —— 判据: req=0 ⇒ 引擎没发；req>0 且 gnt=0 ⇒ 请求没人受理
    $display("[tb] SCNT: rmw_req_hi=%0d sc_gnt_hi=%0d acc_done_hi=%0d",
             rmw_req_n, rmw_gnt_n, rmw_ack_n);
    $display("[tb] FINAL: aw_hs=%0d b_hs=%0d out_done=%0d | sc_gnt=%0d sc_rdval=%0d sc_done=%0d | push=%0d pop=%0d orphan=%0d | clr_beats=%0d",
             c_aw_hs, c_b_hs, c_out_done, c_sc_gnt, c_sc_rdval, c_sc_done,
             c_push, c_pop, c_orphan, dut.clr_beats_issued);
    $display("[tb] FINALOUT: src_q=%0d src_nxt=%0d gap=%b sw=%b | clr_req=%b ldr_req=%b abs_req=%b | mux_req=%b gnt=%b done=%b owner_cnt=%0d | clr_zero=%b",
             dut.out_src_q, dut.out_src_nxt, dut.out_gap, dut.out_sw,
             dut.clr_wr_req, dut.ldr_wr_req, dut.abs_wr_req,
             dut.mux_out_req, dut.mux_out_gnt, dut.mux_out_done,
             dut.owner_cnt, dut.clr_wr_zero);
    $display("[tb] FINALREQ: tstate=%0d clr_busy=%b clr_done=%b | ldr_wr_req=%b abs_wr_req=%b | quant_busy=%b ev_done=%b",
             dut.tstate, dut.clr_busy, dut.clr_done,
             dut.ldr_wr_req, dut.abs_wr_req, dut.quant_busy, dut.ev_done_w);
    // ★§56：T_LDR 的退出条件 = ldr_done = ldr_done_q & out_owner_empty
    $display("[tb] FINALLDR: ldr_done_q=%b ldr_done_p=%b owner_empty=%b owner_cnt=%0d | ldr_busy=%b ldr_state=%0d row=%0d wr_out=%0d | qdone=%b scan_done=%b abs_state=%0d",
             dut.ldr_done_q, dut.ldr_done_p, dut.out_owner_empty, dut.owner_cnt,
             dut.ldr_busy, dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.wr_out,
             dut.quant_done_p, dut.scan_done_w, dut.u_absmax_quant.state);
    // ★§46.4：量化阶段卡死时，SCAN 受理条件 !rd_active 是否被 EV 的残留挡住
    $display("[tb] FINALSCAN: rd_active=%b rd_rem_q=%0d rd_kind=%0d rd_addr_q=%h | scan_req=%b scan_seen=%b scan_ack=%b | scan_rd_valid=%b last=%b | ifq_cnt=%0d hkind=%0d hbeats=%0d",
             dut.u_axi_mux.rd_active, dut.u_axi_mux.rd_rem_q, dut.u_axi_mux.rd_kind_q,
             dut.u_axi_mux.rd_addr_q, dut.u_axi_mux.scan_rd_req, dut.u_axi_mux.scan_req_seen,
             dut.u_axi_mux.scan_rd_ack, dut.scan_rd_valid, dut.scan_rd_last,
             dut.u_axi_mux.ifq_cnt, dut.u_axi_mux.ifq_hkind, dut.u_axi_mux.ifq_hbeats);
    $display("[tb] FINALABS: abs_state=%0d req_hold=%b rd_pending=%b rd_cnt=%0d | ui_rd_req=%b ack=%b valid=%b | ui_sc_act=%b",
             dut.u_absmax_quant.state, dut.u_absmax_quant.req_hold, dut.u_absmax_quant.rd_pending,
             dut.u_absmax_quant.rd_cnt, dut.u_axi_mux.ui_rd_req, dut.u_axi_mux.ui_rd_ack,
             dut.u_axi_mux.ui_rd_valid, dut.u_axi_mux.ui_sc_act);
    // ★DataMover#1（EV 事件读）观测：AR 握手 / 命令握手 / stream 拍数
    $display("[tb] FINALDM: ar_hs=%0d cmd_hs=%0d mv_hs=%0d | seg_left=%0d seg_act=%b | ev_req=%b ev_ack=%b dm_busy=%b dm_bytes=%0d",
              c_dm_ar, c_dm_cmd, c_dm_mv,
              dut.dm_ev_seg_beats_left, dut.dm_ev_seg_active,
              dut.ev_rd_req, dut.ev_rd_ack, dut.dm_ev_busy, dut.dm_ev_bytes_issued);
    $display("[tb] EVDIAG: ev_ar=%0d ev_mv=%0d ev_req_cycles=%0d | no_rdy=%0d no_tvalid=%0d",
              c_ev_ar, c_ev_mv, c_ev_state, c_no_rdy, c_no_tv);
    $display("[tb] EVSTATE: S0=%0d S1=%0d S2=%0d S3=%0d S4=%0d S5=%0d S6=%0d S7=%0d",
              c_st[0],c_st[1],c_st[2],c_st[3],c_st[4],c_st[5],c_st[6],c_st[7]);
    // ★§51.4 纪律：用**累计计数**判断"数据没来"还是"来了没路由"
    $display("[tb] FINALCNT: ui_valid_cnt=%0d scan_valid_cnt=%0d m_ev_rvalid_cnt=%0d | scan_last_cnt=%0d | ifq_hbeats=%0d rd_cnt=%0d total_beats=%0d",
             c_ui_valid, c_scan_valid, c_m_rvalid, c_scan_last,
             dut.u_axi_mux.ifq_hbeats, dut.u_absmax_quant.rd_cnt, dut.u_absmax_quant.total_beats);
    $display("[tb] FINALCNT2: scan_req_cnt=%0d scan_ack_cnt=%0d | scan_rd_beats=%0d",
             c_scan_req, c_scan_ack, dut.u_axi_mux.scan_rd_beats);
    $display("[tb] FINALCNT3: scan_ctx_ui_valid=%0d scan_ctx_axi_rvalid=%0d | ui_valid_cnt=%0d m_ev_rvalid_cnt=%0d",
             c_scan_ui, c_scan_axi, c_ui_valid, c_m_rvalid);
    // ★§48.3：桥内 app 层握手现场（判 rs=R_CMD&&app_rdy=0 / rs=R_CMD&&w_cmd_ph=1 / 数据不来）
    $display("[tb] FINALBRG: ws=%0d | r_act=%b r_take_c=%b w_cmd_ph=%b | app_rdy=%b app_en=%b app_cmd=%0d app_addr=%h",
             dut.u_ui_mig.u_eng.ws, dut.u_ui_mig.u_eng.r_act,
             dut.u_ui_mig.u_eng.r_take_c, dut.u_ui_mig.u_eng.w_cmd_ph,
             dut.app_rdy, dut.app_en, dut.app_cmd, dut.app_addr);
    $display("[tb] FINALBRG2: app_rd_data_valid=%b | r_todo=%0d r_rem=%0d r_pend=%0d of_cnt=%0d r_addr=%h",
             dut.app_rd_data_valid, dut.u_ui_mig.u_eng.r_todo, dut.u_ui_mig.u_eng.r_rem,
             dut.u_ui_mig.u_eng.r_pend, dut.u_ui_mig.u_eng.of_cnt,
             dut.u_ui_mig.u_eng.r_addr);
    // ★§50.3：模型读引擎内部（rd_go/rd_wait/rd_cnt 是 BL=1 下的全部状态）
    //   ★必须 ifdef：u_mig_model 只在 NATIVE_SIM 下例化，否则 AXI base 会 "Error loading design"
`ifdef NATIVE_SIM
    $display("[tb] FINALMODEL: ui_rst=%b rbusy=%b rd_go=%b rd_wait=%0d rd_cnt=%0d r_lat=%0d | app_wdf_rdy=%b wr_open=%b | n_cmd_rd=%0d n_rd_beat=%0d",
             u_mig_model.ui_rst, u_mig_model.rbusy, u_mig_model.rd_go,
             u_mig_model.rd_wait, u_mig_model.rd_cnt, u_mig_model.r_lat,
             dut.app_wdf_rdy, u_mig_model.wr_open,
             u_mig_model.n_cmd_rd, u_mig_model.n_rd_beat);
`endif
    end else begin
      $display("[perf] skipped (abort test mode)");
    end

    // ---- 7) 分层逐字节比对（中间级 Q12 体素 -> 最终 int8）
    if (real_quant != "") begin
      // 真实数据用例：只比交付方 preprocess golden（scratch 是我们预置的，voxel 无需再比）
      compare_file($sformatf("%s/%s_event_i8_hwc.bin", real_quant, ldr_frame),
                   EVENT_OUT_BASE, 2_400_000, "real_quant_event_int8");
      $display("[cmp] voxel_q12 / ldr_u8  skipped (REAL_QUANT mode)");
    end else begin
      // ★§99：比对前先取区域抽样异或
    $display("[tb] VOXCHK: region_xor(first 4096 blk)=%h  | abs_xor_d(all writes)=%h",
             region_xor(SCRATCH_A_BASE, 4096), abs_xor_d);
    // ★§95：8 段采样指纹（对比两模式的差异分布）
    seg_report(SCRATCH_A_BASE, "scratch");
    compare_file({golden_dir, "/voxel_q12_hwc.bin"},  SCRATCH_A_BASE, 9_600_000, "voxel_q12");
      compare_file({golden_dir, "/event_int8_hwc.bin"}, EVENT_OUT_BASE, 2_400_000, "event_int8");
    `ifndef TB_TINY
      compare_file($sformatf("%s/ldr_golden_%s.bin", golden_dir, ldr_frame), LDR_OUT_BASE, 1_440_000, "ldr_u8");
    `else
      $display("[cmp] ldr_u8       skipped (TB_TINY mode, LDR disabled)");
    `endif
    end

    // ---- 8) 判定
    if (g_mism == 0) $display("==> E2E COMPARE: PASS @%0t", $time);
    else             $display("==> E2E COMPARE: FAIL (%0d bytes differ) @%0t", g_mism, $time);

    $finish;
  end

`ifdef TB_APS4K
  // ▶ 3 字节缺陷诊断（仅 TB_APS4K ✓，不动主流程 ✓）：
  //   对 3 个已知错点，dump 其 3×3 源字节（按 v2 通道映射 + 单行 stride 11520、ROI 240/60）
  //   并与"规则值 (Σ9+4)*1821>>14"以及 DUT 实际输出对拍 ⇒ 一眼看出是取错行/列/通道/拍边界
  final begin
    int offs [0:2];
    int k, off, idx, r, c, ch, s, a, dy, dx;
    logic [7:0] dut_b, exp_b;
    offs[0] = 178477;
    offs[1] = 493876;
    offs[2] = 523576;
    for (k = 0; k < 3; k++) begin
      off = offs[k];
      idx = off / 3;
      r   = idx / 800;
      c   = idx % 800;
      ch  = off % 3;
      s   = 0;
      dut_b = mem[LDR_OUT_BASE[25:0] + off];
      $write("[dbg3] off=%0d r=%0d c=%0d ch=%0d src:", off, r, c, ch);
      for (dy = 0; dy < 3; dy++)
        for (dx = 0; dx < 3; dx++) begin
          a = APS_BASE[25:0] + (3*(60+r)+dy)*11520 + (3*(240+c)+dx)*3 + (2-ch);
          s = s + 32'(mem[a]);
          $write(" %02h", mem[a]);
        end
      exp_b = 8'(((s + 4) * 1821) >> 14);
      $display(" | rule=%02h DUT=%02h %s", exp_b, dut_b, (exp_b === dut_b) ? "same" : "DIFF");
    end
  end
`endif
`ifdef DIAG_EVT
  // ▶ 诊断（+define+DIAG_EVT ✓）：周期性打印 evt_reader 内部状态，用于定位"窗尾越界"卡死现场 ✓
  int  diag_cyc = 0;
  int  diag_last = -1;
  always_ff @(posedge clk) begin
    if (reset_n) begin
      diag_cyc <= diag_cyc + 1;
      if ((diag_cyc % 20000 == 0) || (int'(dut.u_evt_reader.state) !== diag_last)) begin
        diag_last <= int'(dut.u_evt_reader.state);
        $display("[diag] t=%0d st=%0d sk_lo=%0d sk_hi=%0d ph=%b stS=%0d stE=%0d rd_req=%b vld=%b rdy=%b nbeat=%0d bufv=%b sdone=%b done=%b acc=%0d drop=%0d",
                 $time, dut.u_evt_reader.state, dut.u_evt_reader.sk_lo, dut.u_evt_reader.sk_hi,
                 dut.u_evt_reader.sk_phase, dut.u_evt_reader.st_start, dut.u_evt_reader.st_end,
                 dut.u_evt_reader.rd_req, dut.u_evt_reader.rd_valid, dut.u_evt_reader.rd_ready,
                 dut.u_evt_reader.beat_cnt, dut.u_evt_reader.beat_buf_v,
                 dut.u_evt_reader.stream_done, dut.u_evt_reader.done,
                 dut.u_evt_reader.accepted, dut.u_evt_reader.dropped);
      end
    end
  end
`endif
  // ================================================================ SC 事务统计（诊断用）
  //   目的：测出 T_EVT 期间每笔 SC 的 "gnt→done 时长" 与 "相邻 gnt 间隔"，
  //   判断 48 拍/笔的构成（读延迟 / 写回 / 握手），避免盲改读机。
  //   ⚠ TB 原有的 `u_ev_mux.*` 统计在 native 下恒为 0（SC 走 u_mux_ui），故这里用顶层信号。
  longint unsigned tb_sc_cyc      = 0;
  int unsigned     tb_sc_gnt_cnt  = 0;
  int unsigned     tb_sc_done_cnt = 0;
  longint unsigned tb_sc_last_gnt = 0;
  longint unsigned tb_sc_gap_sum  = 0;
  int unsigned     tb_sc_gap_max  = 0;
  int unsigned     tb_sc_gap_n    = 0;
  longint unsigned tb_sc_dur_sum  = 0;
  int unsigned     tb_sc_dur_max  = 0;
  int unsigned     tb_sc_dur_n    = 0;
  bit              tb_sc_inflight = 0;

  // ---- 多笔在飞的**前提条件**统计（判断瓶颈在上游请求源还是 mux 门控）
  longint unsigned tb_req_hi   = 0;   // dut.acc_rmw_req 为高的拍数
  longint unsigned tb_cyc_all  = 0;
  int unsigned     tb_scgo_cnt = 0;   // u_mux_ui.sc_go 次数
  longint unsigned tb_ifq_sum  = 0;   // ifq_cnt 累加（求均值）
  int unsigned     tb_ifq_max  = 0;
  int unsigned     tb_sent_sum = 0;   // eng_sent 的 popcount 累加（有几个引擎在飞）
  int unsigned     tb_sent_max = 0;

  always @(posedge dut.clk) begin
    tb_cyc_all  <= tb_cyc_all + 1;
    if (dut.acc_rmw_req)          tb_req_hi   <= tb_req_hi + 1;
    // u_mux_ui 层次名不可达（可能在 generate 内），暂不统计 sc_go
    // ifq_cnt 同上，暂不统计
    
    // ★eng_sent 在 top 里从未实现（残留引用），改用它实际存在的在飞标志 pend_v
    tb_sent_sum <= tb_sent_sum + $countones({1'b0, dut.pend_v});
    if ($countones({1'b0, dut.pend_v}) > tb_sent_max) tb_sent_max <= $countones({1'b0, dut.pend_v});
  end

  always @(posedge dut.clk) begin
    tb_sc_cyc <= tb_sc_cyc + 1;
    if (dut.sc_gnt) begin
      tb_sc_gnt_cnt <= tb_sc_gnt_cnt + 1;
      if (tb_sc_gnt_cnt > 0) begin
        longint unsigned g;
        g = tb_sc_cyc - tb_sc_last_gnt;
        tb_sc_gap_sum <= tb_sc_gap_sum + g;
        tb_sc_gap_n   <= tb_sc_gap_n + 1;
        if (g > tb_sc_gap_max) tb_sc_gap_max <= int'(g);
      end
      tb_sc_last_gnt <= tb_sc_cyc;
      tb_sc_inflight <= 1'b1;
    end
    if (dut.acc_done) begin
      tb_sc_done_cnt <= tb_sc_done_cnt + 1;
      if (tb_sc_inflight) begin
        longint unsigned d;
        d = tb_sc_cyc - tb_sc_last_gnt;
        tb_sc_dur_sum <= tb_sc_dur_sum + d;
        tb_sc_dur_n   <= tb_sc_dur_n + 1;
        if (d > tb_sc_dur_max) tb_sc_dur_max <= int'(d);
        tb_sc_inflight <= 1'b0;
      end
    end
  end

  final begin
    $display("[sc] ==== SC 事务统计（native: u_mux_ui）====");
    $display("[sc] gnt=%0d done=%0d", tb_sc_gnt_cnt, tb_sc_done_cnt);
    if (tb_sc_gap_n > 0)
      $display("[sc] 相邻 gnt 间隔 : avg=%0d  max=%0d  n=%0d 拍",
               tb_sc_gap_sum / tb_sc_gap_n, tb_sc_gap_max, tb_sc_gap_n);
    if (tb_sc_dur_n > 0)
      $display("[sc] gnt->done 时长 : avg=%0d  max=%0d  n=%0d 拍",
               tb_sc_dur_sum / tb_sc_dur_n, tb_sc_dur_max, tb_sc_dur_n);
    $display("[sc] ---- 多笔在飞的前提条件 ----");
    $display("[sc] acc_rmw_req 高电平占空比 : %0d/%0d 拍 = %0d.%0d%%",
             tb_req_hi, tb_cyc_all,
             (tb_cyc_all>0)? (tb_req_hi*100/tb_cyc_all):0,
             (tb_cyc_all>0)? ((tb_req_hi*1000/tb_cyc_all)%10):0);
    $display("[sc] u_mux_ui.sc_go 次数      : %0d", tb_scgo_cnt);
    $display("[sc] u_mux_ui.ifq_cnt        : avg=%0d  max=%0d",
             (tb_cyc_all>0)? (tb_ifq_sum/tb_cyc_all):0, tb_ifq_max);
    $display("[sc] eng_sent popcount        : avg=%0d.%0d  max=%0d",
             (tb_cyc_all>0)? (tb_sent_sum/tb_cyc_all):0,
             (tb_cyc_all>0)? ((tb_sent_sum*10/tb_cyc_all)%10):0,
             tb_sent_max);
  end

endmodule

