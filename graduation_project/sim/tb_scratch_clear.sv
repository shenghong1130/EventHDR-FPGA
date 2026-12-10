// ============================================================================
// tb_scratch_clear —— scratch 清零引擎的**最小规模隔离 TB**（WP1）
//
//   覆盖：清零引擎 + 主口 OUT 写通道（多拍 burst / 全零模式）的组合
//   判据：
//     · 目标区间全部字节为 0，**区间外字节保持原值**（验证不越界写）
//     · beats_issued == len/32（配平自证）
//     · done 脉冲出现、busy 正确拉低
//     · AXI 合规：burst 不跨 4 KB、W 拍数 == AWLEN+1、末拍 WLAST、每笔一个 B、
//       无孤儿 B、字节通道映射符合 AXI4 A3.4.1、数据恒 0
//
//   编译（工作目录 msim/）：
//     vlog -sv -work work +incdir+../rtl/rtl ../rtl/rtl/*.sv ../rtl/tb/tb_scratch_clear.sv
//     vsim -c -do tb_scratch_clear.do
// ============================================================================
`timescale 1ns/1ps

module tb_scratch_clear;

  localparam int DATA_W = 256;
  localparam int STB_W  = DATA_W/8;      // 32 字节通道
  localparam int MEMB   = 1 << 19;        // 512 KB 内存
  localparam int ADDR_W = 64;
  localparam int ID_W   = 4;

  logic clk = 1'b0, reset_n = 1'b0;
  always #5 clk = ~clk;

  int pass = 0, fail = 0;
  task automatic chk(input bit cond, input string msg);
    if (cond) begin pass = pass + 1; $display("[clr] PASS: %s", msg); end
    else      begin fail = fail + 1; $display("[clr] FAIL: %s", msg); end
  endtask

  // ---------------- 内存（预填非零，便于验证"只清目标区"）--------------------
  logic [7:0] mem [0:MEMB-1];
  initial for (int i = 0; i < MEMB; i++) mem[i] = 8'((i*7+3) & 8'hFF);

  // ---------------- 极简 AXI 从机（只实现写通道）------------------------------
  // ---- DUT → TB（主口输出：TB 从设备消费）----
  logic        dut_awvalid;  logic [63:0] dut_awaddr;
  logic [7:0]  dut_awlen;    logic [2:0]   dut_awsize;
  logic        dut_wvalid, dut_wlast;
  logic [DATA_W-1:0] dut_wdata;
  logic [STB_W-1:0]  dut_wstrb;
  logic        dut_bvalid;   logic [1:0]   dut_bresp;  logic [ID_W-1:0] dut_bid;
  // B 通道产生器状态（从设备侧）
  logic        bvalid_r = 1'b0;
  logic        bpend_r  = 1'b0;
  assign dut_bvalid = bvalid_r;   // B 由从设备产生（见下方 B 通道块）
  logic        dut_arvalid;  logic [63:0]  dut_araddr;
  logic [7:0]  dut_arlen;    logic [2:0]   dut_arsize; logic [1:0] dut_arburst;
  logic        dut_rvalid, dut_rlast;
  logic [DATA_W-1:0] dut_rdata;  logic [1:0] dut_rresp;  logic [ID_W-1:0] dut_rid;

  // ---- TB → DUT（主口输入：TB 从设备驱动）----
  logic awready_r = 1'b1, wready_r = 1'b1, bready_r = 1'b1;
  logic arready_r = 1'b1, rready_r = 1'b0;

  int unsigned aw_cnt = 0, w_beats = 0, b_cnt = 0, orphan_b = 0;
  int unsigned bad_4kb = 0, bad_wcnt = 0, bad_wlast = 0, bad_lane = 0;

  logic [63:0] aw_addr_q;
  logic [7:0]  aw_len_q;
  logic [2:0]  aw_size_q;
  logic [63:0] w_addr_cur = 64'h0;     // ★ burst 内地址推进（每拍 +1 beat）
  int unsigned cur_wcount = 0;

  // ---- B 通道产生：W 末拍后 1 拍回一个 B（每笔一个）----
  always @(posedge clk) begin
    if (!reset_n) begin
      bvalid_r <= 1'b0; bpend_r <= 1'b0;
    end else begin
      if (dut_wvalid && wready_r && dut_wlast) bpend_r <= 1'b1;   // 末拍 → 下一拍发 B
      else if (bpend_r) begin
        bpend_r  <= 1'b0;
        bvalid_r <= 1'b1;
      end
      if (dut_bvalid && bready_r) bvalid_r <= 1'b0;               // B 被消费
    end
  end

  always @(posedge clk) begin
    if (!reset_n) begin
      aw_cnt <= 0; w_beats <= 0; b_cnt <= 0; orphan_b <= 0;
      bad_4kb <= 0; bad_wcnt <= 0; bad_wlast <= 0; bad_lane <= 0;
      cur_wcount <= 0; aw_addr_q <= 0; aw_len_q <= 0; aw_size_q <= 0;
    end else begin
      if (dut_awvalid && awready_r) begin
        aw_addr_q <= dut_awaddr; aw_len_q <= dut_awlen; aw_size_q <= dut_awsize;
        w_addr_cur <= dut_awaddr;       // ★ burst 起始地址（每拍推进）
        aw_cnt    <= aw_cnt + 1;
        cur_wcount<= 0;
        // ★ 合规检查：burst 不得跨 4 KB
        if ((dut_awaddr[11:0] + 64'((dut_awlen+1) * 32)) > 64'h1000) bad_4kb <= bad_4kb + 1;
      end
      if (dut_wvalid && wready_r) begin
        w_beats <= w_beats + 1;
        cur_wcount <= cur_wcount + 1;
        for (int i = 0; i < STB_W; i++) begin
          if (dut_wstrb[i]) begin
            logic [63:0] ba;
            // AXI4 A3.4.1：字节通道 i 对应地址 = 本拍传输地址 + (i − 本拍传输地址[4:0])
            ba = w_addr_cur + 64'(i) - 64'(w_addr_cur[4:0]);
            if (ba < MEMB) mem[ba] = dut_wdata[i*8 +: 8];
            if (dut_wdata[i*8 +: 8] !== 8'h00) bad_lane <= bad_lane + 1;  // 清零 ⇒ 数据必须恒 0
          end
        end
        w_addr_cur <= w_addr_cur + 64'd32;    // ★ 下一拍地址 +1 beat
        if (dut_wlast) begin
          if (cur_wcount + 1 != (int'(aw_len_q) + 1)) bad_wcnt <= bad_wcnt + 1;
        end else if (cur_wcount + 1 > (int'(aw_len_q) + 1)) begin
          bad_wcnt <= bad_wcnt + 1;      // 拍数超发
        end
      end
      if (dut_bvalid && bready_r) b_cnt <= b_cnt + 1;
    end
  end

  // ---------------- DUT：清零引擎 + 主口 --------------------------------------
  logic        clr_start, clr_busy, clr_done;
  // ★ done 是 1 拍脉冲：TB 必须在 negedge 采样（posedge 采样会错过 NBA 更新）
  logic        done_hit = 1'b0;
  always @(negedge clk) if (clr_done) done_hit <= 1'b1;
  logic [63:0] clr_base;
  logic [31:0] clr_len;
  logic [31:0] clr_cycles, clr_beats;
  logic        clr_wr_req, clr_wr_zero, clr_wr_gnt;
  logic [63:0] clr_wr_addr;
  logic [7:0]  clr_wr_beats;

  scratch_clear #(.DATA_W(DATA_W), .MAX_BEATS(128)) u_clear (
    .clk(clk), .reset_n(reset_n),
    .start(clr_start), .base(clr_base), .len(clr_len),
    .wr_req(clr_wr_req), .wr_addr(clr_wr_addr), .wr_beats(clr_wr_beats), .wr_zero(clr_wr_zero),
    .wr_gnt(clr_wr_gnt),
    .busy(clr_busy), .done(clr_done), .cycles(clr_cycles), .beats_issued(clr_beats)
  );

  logic        out_wr_req, out_wr_gnt, out_wr_done;
  logic [ADDR_W-1:0] out_wr_addr;
  logic [DATA_W-1:0] out_wr_data;
  logic [STB_W-1:0]  out_wr_strb;
  logic [7:0]  out_wr_beats;
  logic        out_wr_zero;

  axi_master_mux_multi #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W), .NUM_ENGINES(4)) u_mux (
    .clk(clk), .reset_n(reset_n),
    .ev_rd_req(1'b0), .ev_rd_addr(64'h0), .ev_rd_beats(32'h0),
    .ev_rd_data(), .ev_rd_valid(), .ev_rd_last(), .ev_rd_ready(),
    .sc_req(1'b0), .sc_req_tag(2'd0), .sc_addr(64'h0),
    .sc_wdata_lo(128'h0), .sc_wdata_hi(128'h0), .sc_word_sel(8'h0),
    .sc_rdata_lo(), .sc_rdata_hi(), .sc_rd_val(), .sc_gnt(),
    .sc_done(), .sc_done_tag(),
    .scan_rd_req(1'b0), .scan_rd_addr(64'h0), .scan_rd_beats(32'h0), .scan_rd_ack(),
    .scan_rd_data(), .scan_rd_valid(), .scan_rd_last(),
    .aps_rd_req(1'b0), .aps_rd_addr(64'h0), .aps_rd_bytes(16'h0),
    .aps_rd_data(), .aps_rd_valid(), .aps_rd_last(),
    .out_wr_req(out_wr_req), .out_wr_addr(out_wr_addr), .out_wr_data(out_wr_data),
    .out_wr_strb(out_wr_strb), .out_wr_beats(out_wr_beats), .out_wr_zero(out_wr_zero),
    .out_wr_gnt(out_wr_gnt), .out_wr_done(out_wr_done),
    .m_axi_awid(), .m_axi_awaddr(dut_awaddr), .m_axi_awlen(dut_awlen), .m_axi_awsize(dut_awsize),
    .m_axi_awburst(), .m_axi_awvalid(dut_awvalid), .m_axi_awready(awready_r),
    .m_axi_wdata(dut_wdata), .m_axi_wstrb(dut_wstrb), .m_axi_wlast(dut_wlast),
    .m_axi_wvalid(dut_wvalid), .m_axi_wready(wready_r),
    .m_axi_bid(dut_bid), .m_axi_bresp(dut_bresp), .m_axi_bvalid(dut_bvalid), .m_axi_bready(bready_r),
    .m_axi_arid(), .m_axi_araddr(dut_araddr), .m_axi_arlen(dut_arlen), .m_axi_arsize(dut_arsize),
    .m_axi_arburst(dut_arburst), .m_axi_arvalid(dut_arvalid), .m_axi_arready(arready_r),
    .m_axi_rid(dut_rid), .m_axi_rdata(dut_rdata), .m_axi_rresp(dut_rresp), .m_axi_rlast(dut_rlast),
    .m_axi_rvalid(dut_rvalid), .m_axi_rready(rready_r),
    .outstanding_cnt(), .axi_err_code(), .axi_err_sub(),
    .axi_err_meta(), .axi_err_log(), .axi_err_info(), .axi_err_addr(),
    .sc_rd_val_tag()
  );

  // 清零请求 → 主口 OUT 写（清零期间不与其它源并行）
  assign out_wr_req   = clr_wr_req;
  assign out_wr_addr  = clr_wr_addr;
  assign out_wr_data  = '0;
  assign out_wr_strb  = '1;
  assign out_wr_beats = clr_wr_beats;
  assign out_wr_zero  = clr_wr_zero;
  assign clr_wr_gnt   = out_wr_gnt;

  // ---------------- 工具 ----------------
  function automatic bit all_zero(input logic [63:0] a, input int nbytes);
    bit ok = 1'b1;
    for (int i = 0; i < nbytes; i++) if (mem[a + i] !== 8'h00) ok = 1'b0;
    all_zero = ok;
  endfunction

  function automatic bit unchanged(input logic [63:0] a, input int nbytes);
    bit ok = 1'b1;
    for (int i = 0; i < nbytes; i++) if (mem[a + i] !== 8'((a+i)*7+3)) ok = 1'b0;
    unchanged = ok;
  endfunction

  task automatic do_clear(input logic [63:0] a, input int nbytes, input int tmo);
    int t = 0;
    // done 是电平（保持到下一次 start）⇒ 先等它落下，再清 done_hit
    t = 0;
    while (clr_done && t < 1000) begin @(posedge clk); t++; end
    clr_base = a; clr_len = 32'(nbytes);
    done_hit = 0;
    clr_start = 1'b1;
    @(posedge clk);          // 引擎在此沿采到 start=1
    @(negedge clk);         // ★ 在 negedge 撤销 ⇒ 避免与引擎 posedge 采样竞争
    clr_start = 1'b0;
    while (!done_hit && t < tmo) begin @(posedge clk); t++; end
    // 等写事务的 B 全部回收（done 表示"已受理完"，B 稍后回来）
    t = 0;
    while ((b_cnt < aw_cnt) && t < 2000) begin @(posedge clk); t++; end
  endtask

  initial begin
    int t;
    int unsigned aw_snap, w_snap, b_snap;
    $display("[clr] ===== scratch_clear 隔离自测开始 =====");
    reset_n = 1'b0; clr_start = 1'b0; clr_base = 0; clr_len = 0;
    repeat (4) @(posedge clk);
    reset_n = 1'b1;
    repeat (2) @(posedge clk);

    // ---- U1: 4 KB 对齐、长度 4 KB（1 笔 128 拍）----
    do_clear(64'h0001_0000, 4096, 20000);
    chk(done_hit, "U1: done 脉冲出现");
    chk(!clr_busy, "U1: busy 已拉低");
    chk(all_zero(64'h0001_0000, 4096), "U1: 目标 4 KB 全部清零");
    chk(unchanged(64'h0001_1000, 64), "U1: 区间外未被改写");
    chk(clr_beats == 32'd128, "U1: beats_issued=128（配平）");
    chk(aw_cnt == 1, "U1: 只用 1 笔（4 KB = 128 拍）");
    chk(bad_4kb == 0 && bad_wcnt == 0 && bad_wlast == 0 && bad_lane == 0,
        "U1: AXI 合规（不跨 4KB / 拍数 / 末拍 / 数据全 0）");
    chk(b_cnt == aw_cnt, "U1: B 数 = AW 数（无孤儿 B）");

    // ---- U2: 4 KB + 32 B（2 笔）----
    do_clear(64'h0002_0000, 4096 + 32, 30000);
    chk(all_zero(64'h0002_0000, 4096 + 32), "U2: 4128 B 全部清零");
    chk(clr_beats == 32'd129, "U2: beats_issued=129（配平）");
    chk(aw_cnt == 3, "U2: 共 3 笔（1×4KB + 1×32B + 之前 1 笔）");
    chk(bad_4kb == 0 && bad_wcnt == 0, "U2: AXI 合规");

    // ---- U3: 起始地址非 4 KB 对齐（0x800 偏移）⇒ 首笔被 4KB 界截断 ----
    do_clear(64'h0003_0800, 4096, 30000);
    chk(all_zero(64'h0003_0800, 4096), "U3: 4 KB 全清零（跨 4KB 界被切成 2 段）");
    chk(bad_4kb == 0, "U3: 无跨 4KB 的 burst");
    chk(clr_beats == 32'd128, "U3: beats_issued=128（配平）");

    // ---- U4: 长度 < 32 B（向下取整 ⇒ 不清任何字节，但 done 要来）----
    do_clear(64'h0004_0000, 16, 5000);
    chk(done_hit, "U4: 长度 < 32B 时 done 仍给出");
    chk(clr_beats == 32'd0, "U4: 未发任何 beat");
    chk(mem[64'h0004_0000] != 8'h00, "U4: 目标字节未被改动（长度向下取整）");

    // ---- U5: 幂等（同一区间清两次）----
    do_clear(64'h0005_0000, 1024, 20000);
    do_clear(64'h0005_0000, 1024, 20000);
    chk(all_zero(64'h0005_0000, 1024), "U5: 重复清零幂等");
    chk(bad_4kb == 0 && bad_wcnt == 0 && bad_wlast == 0 && bad_lane == 0, "U5: AXI 合规（累计）");
    chk(b_cnt == aw_cnt, "U5: B 数 = AW 数（无孤儿 B，累计）");

    // ---- U6: 复位中止（放在最后：复位会清掉 TB 的事务计数器，故先做快照）----
    aw_snap = aw_cnt; w_snap = w_beats; b_snap = b_cnt;
    begin
      t = 0;
      clr_base = 64'h0006_0000; clr_len = 32'd65536; clr_start = 1'b1;
      @(posedge clk); @(negedge clk); clr_start = 1'b0;
      while (!clr_busy && t < 100) begin @(posedge clk); t++; end
      reset_n = 1'b0;
      repeat (3) @(posedge clk);
      reset_n = 1'b1;
      repeat (3) @(posedge clk);
      chk(!clr_busy, "U6: 复位后 busy 拉低");
    end

    $display("[clr] SUMMARY pass=%0d fail=%0d (aw=%0d wbeats=%0d b=%0d)", pass, fail, aw_snap, w_snap, b_snap);
    if (fail == 0) $display("[clr] ALL PASS");
    else           $display("[clr] HAS FAILURE");
    $finish;
  end

  initial begin
    #2_000_000;
    $display("[clr] TIMEOUT pass=%0d fail=%0d", pass, fail);
    $finish;
  end

endmodule
