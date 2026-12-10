// ============================================================================
//  axi_master_mux_multi 独立自测（不接 DUT，秒级）
//  覆盖历史上出过问题的形态：
//    T1 EV 单拍读                 T2 SCAN 32 拍读（恰好跨 4KB 边界）
//    T3 APS 120 拍读（LDR 行读）   T4 SC 单 beat RMW
//    T5 SC 2-beat 合并（lo/hi）    T6 OUT 连续写 64 笔（B 延迟 1）
//    T7 OUT 连续写 32 笔（B 延迟 32，压 out_owner/wr_fifo）
//    T8 合并压测（随机撤 wready/arready 下的 T2+T6）
//  判据：
//    · axi_err_code 始终为 0（含 "b_hs && wr_empty" 孤儿 B）
//    · out_wr_gnt 次数 == out_wr_done 次数 == 写入笔数
//    · 读回数据逐拍与存储器一致（按 AXI 字节通道重建）
// ============================================================================
`timescale 1ns/1ps

// ★2026-10-28 改名：tb_axi_mux_selfcheck → tb_mux_selfcheck
//   理由：架构定案为 AXI+UI 单一路径，TB 名里带 "axi" 会让人误以为它只测 AXI 通路；
//   实际它测的是 axi_master_mux_multi（主口仲裁，含 SC/SCAN/EV/APS/OUT 全部 kind）。
module tb_mux_selfcheck;

  localparam int ADDR_W = 64;
  localparam int DATA_W = 256;
  localparam int STB_W  = DATA_W/8;
  localparam int ID_W   = 4;
  localparam int NE     = 4;                 // 引擎数
  localparam int MEMB   = 1 << 20;           // 1 MB
  localparam int BQ_D   = 64;

  logic clk = 0, reset_n = 0;
  always #5 clk = ~clk;

  // ---------------- DUT 端口 ----------------
  logic              ev_rd_req = 0;
  logic [63:0]       ev_rd_addr = 0;
  logic [31:0]       ev_rd_beats = 0;
  logic [DATA_W-1:0] ev_rd_data;
  logic              ev_rd_valid, ev_rd_last;
  logic              ev_rd_ready = 1;

  logic              sc_req = 0;
  logic [1:0]        sc_req_tag = 0;
  logic [63:0]       sc_addr = 0;
  logic [NE*32-1:0]  sc_wdata_lo = '0, sc_wdata_hi = '0;
  logic [NE*2-1:0]   sc_word_sel = '0;
  logic [31:0]       sc_rdata_lo, sc_rdata_hi;
  logic              sc_rd_val, sc_done, sc_gnt;
  logic [1:0]        sc_rd_val_tag, sc_done_tag;

  logic              scan_rd_req = 0;
  logic              scan_rd_ack = 0;      // ★ 受理应答（合规请求方：收到 ack 即撤请求）
  logic [63:0]       scan_rd_addr = 0;
  logic [31:0]       scan_rd_beats = 0;
  logic [DATA_W-1:0] scan_rd_data;
  logic              scan_rd_valid, scan_rd_last;

  logic              aps_rd_req = 0;
  logic [63:0]       aps_rd_addr = 0;
  logic [15:0]       aps_rd_bytes = 0;
  logic [DATA_W-1:0] aps_rd_data;
  logic              aps_rd_valid, aps_rd_last;

  logic              out_wr_req = 0;
  logic [7:0]        out_wr_beats = 8'd1;   // ★WP1：本笔写总拍数（1=单拍）
  logic              out_wr_zero = 1'b0;    // ★WP1：全零写模式
  logic [63:0]       out_wr_addr = 0;
  logic [DATA_W-1:0] out_wr_data = '0;
  logic [STB_W-1:0]  out_wr_strb = '1;
  logic              out_wr_gnt, out_wr_done;

  logic [ID_W-1:0]   m_awid, m_bid, m_arid, m_rid;
  logic [63:0]       m_awaddr, m_araddr;
  logic [7:0]        m_awlen, m_arlen;
  logic [2:0]        m_awsize, m_arsize;
  logic [1:0]        m_awburst, m_arburst, m_bresp, m_rresp;
  logic [DATA_W-1:0] m_wdata, m_rdata;
  logic [STB_W-1:0]  m_wstrb;
  logic              m_awvalid, m_awready, m_wvalid, m_wready, m_wlast;
  logic              m_bvalid, m_bready, m_arvalid, m_arready, m_rvalid, m_rready, m_rlast;
  logic [31:0]       outstanding_cnt;
  logic [3:0]        axi_err_code;
  logic [31:0]       axi_err_sub;

  // 从机时序参数（可由 plusarg 覆盖）
  int b_lat = 1, r_lat = 1;
  int unsigned seed = 1;

  axi_master_mux_multi #(.ADDR_W(ADDR_W), .DATA_W(DATA_W), .ID_W(ID_W), .NUM_ENGINES(NE)) dut (
    .clk(clk), .reset_n(reset_n),
    .ev_rd_req(ev_rd_req), .ev_rd_addr(ev_rd_addr), .ev_rd_beats(ev_rd_beats),
    .ev_rd_data(ev_rd_data), .ev_rd_valid(ev_rd_valid), .ev_rd_last(ev_rd_last), .ev_rd_ready(ev_rd_ready),
    .sc_req(sc_req), .sc_req_tag(sc_req_tag), .sc_addr(sc_addr),
    .sc_wdata_lo(sc_wdata_lo), .sc_wdata_hi(sc_wdata_hi), .sc_word_sel(sc_word_sel),
    .sc_rdata_lo(sc_rdata_lo), .sc_rdata_hi(sc_rdata_hi), .sc_rd_val(sc_rd_val),
    .sc_done(sc_done), .sc_gnt(sc_gnt), .sc_rd_val_tag(sc_rd_val_tag), .sc_done_tag(sc_done_tag),
    .scan_rd_req(scan_rd_req), .scan_rd_addr(scan_rd_addr), .scan_rd_beats(scan_rd_beats),
    .scan_rd_ack(scan_rd_ack),
    .scan_rd_data(scan_rd_data), .scan_rd_valid(scan_rd_valid), .scan_rd_last(scan_rd_last),
    .aps_rd_req(aps_rd_req), .aps_rd_addr(aps_rd_addr), .aps_rd_bytes(aps_rd_bytes),
    .aps_rd_data(aps_rd_data), .aps_rd_valid(aps_rd_valid), .aps_rd_last(aps_rd_last),
    .out_wr_req(out_wr_req), .out_wr_addr(out_wr_addr), .out_wr_data(out_wr_data),
    .out_wr_strb(out_wr_strb), .out_wr_gnt(out_wr_gnt), .out_wr_done(out_wr_done),
    .out_wr_beats(out_wr_beats), .out_wr_zero(out_wr_zero),
    .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen), .m_axi_awsize(m_awsize),
    .m_axi_awburst(m_awburst), .m_axi_awvalid(m_awvalid), .m_axi_awready(m_awready),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
    .m_axi_wvalid(m_wvalid), .m_axi_wready(m_wready),
    .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(m_bvalid), .m_axi_bready(m_bready),
    .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen), .m_axi_arsize(m_arsize),
    .m_axi_arburst(m_arburst), .m_axi_arvalid(m_arvalid), .m_axi_arready(m_arready),
    .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp), .m_axi_rlast(m_rlast),
    .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready),
    .outstanding_cnt(outstanding_cnt), .axi_err_code(axi_err_code), .axi_err_sub(axi_err_sub)
  );

  // ---------------- 极简 AXI 从机 + 存储器 ----------------
  logic [7:0] mem [0:MEMB-1];
  initial for (int i = 0; i < MEMB; i++) mem[i] = 8'((i * 7 + 3) & 8'hFF);

  logic        rnd_ready = 0;      // 1 = 随机撤 ready
  logic        awready_r = 0, wready_r = 0, arready_r = 0, bvalid_r = 0;

  // AW
  logic [63:0] aw_addr_q; logic [7:0] aw_len_q; logic [2:0] aw_size_q;
  logic        w_active; logic [7:0] wcnt;
  assign m_awready = awready_r;
  assign m_wready  = w_active && wready_r;
  // 注：m_bready / m_rready 是 mux 的输出，TB 不得驱动

  // B 队列
  int unsigned bdue [0:BQ_D-1];
  logic [7:0]  bwp = 0, brp = 0, bcnt = 0;
  int unsigned cyc = 0;
  assign m_bvalid = (bcnt > 0) && (cyc >= bdue[brp]);
  assign m_bid    = '0;
  assign m_bresp  = 2'b00;

  // R
  logic        r_active; logic [63:0] r_addr_q; logic [7:0] r_len_q; logic [7:0] rcnt; logic [2:0] r_size_q;
  int unsigned rwait;
  assign m_arready = arready_r;
  assign m_rvalid  = r_active && (rwait == 0);
  assign m_rlast   = r_active && (rcnt == r_len_q);
  assign m_rresp   = 2'b00;
  assign m_rid     = '0;

  logic [63:0] w_addr_cur;
  assign w_addr_cur = (wcnt == 0) ? aw_addr_q : aw_addr_q + 64'(wcnt) * 64'(1 << aw_size_q);

  always @(posedge clk) begin
    cyc <= cyc + 1;
    if (!reset_n) begin
      awready_r <= 0; wready_r <= 0; arready_r <= 0;
      w_active <= 0; wcnt <= 0; bwp <= 0; brp <= 0; bcnt <= 0;
      r_active <= 0; rcnt <= 0; rwait <= 0;
    end else begin
      // ready 生成（可随机撤）
      awready_r <= rnd_ready ? (($urandom(seed) % 3) != 0) : 1'b1;
      arready_r <= rnd_ready ? (($urandom(seed) % 3) != 0) : 1'b1;
      wready_r  <= rnd_ready ? (($urandom(seed) % 3) != 0) : 1'b1;

      // AW 握手
      if (m_awvalid && m_awready) begin
        aw_addr_q <= m_awaddr; aw_len_q <= m_awlen; aw_size_q <= m_awsize;
        w_active <= 1'b1; wcnt <= 0;
      end
      // W 握手（按 strb 字节写）
      //   ★ AXI4 窄传输映射（A3.4.1）：本拍字节通道 i 对应的地址 = 传输地址 + (i − 传输地址[4:0])。
      //     原写法 w_addr_cur + i 等价于"整拍 32B 传输"的假设，对 4B 窄写（SC 通路）会算错地址，
      //     导致 TB 误判"数据写到了 +4/+8 处"。32B 传输时传输地址 32B 对齐 ⇒ 该式退化为原式。
      if (w_active && m_wvalid && m_wready) begin
        for (int i = 0; i < STB_W; i++)
          if (m_wstrb[i]) mem[(w_addr_cur + 64'(i) - 64'(w_addr_cur[4:0])) % MEMB] = m_wdata[i*8 +: 8];
        if (m_wlast) begin
          w_active <= 1'b0;
          if (bcnt < BQ_D) begin bdue[bwp] <= cyc + ((b_lat > 1) ? b_lat - 1 : 0);
                                    bwp <= bwp + 1; bcnt <= bcnt + 1; end
        end else wcnt <= wcnt + 1;
      end
      // B 出队
      if (m_bvalid && m_bready) begin brp <= brp + 1; bcnt <= bcnt - 1; end
      // AR 握手
      if (m_arvalid && m_arready) begin
        r_addr_q <= m_araddr; r_len_q <= m_arlen; r_size_q <= m_arsize; rcnt <= 0; r_active <= 1'b1;
        rwait <= (r_lat > 1) ? r_lat - 1 : 0;
      end
      // R 拍
      if (r_active) begin
        if (rwait != 0) rwait <= rwait - 1;
        else if (m_rvalid && m_rready) begin
          if (rcnt == r_len_q) r_active <= 1'b0; else rcnt <= rcnt + 1;
        end
      end
    end
  end

  // R 数据：从 r_addr_q 起的 32B（非对齐基址），逐字节对齐到 lane
  always_comb begin
    logic [4:0] lane;
    lane = r_addr_q[4:0];
    m_rdata = '0;
    if (r_active)
      for (int i = 0; i < STB_W; i++)
        if ((lane + i) < STB_W)
          m_rdata[(lane+i)*8 +: 8] = mem[(r_addr_q + 64'(rcnt)*64'(1 << r_size_q) + 64'(i)) % MEMB];
  end

  // ---------------- SC/OUT 写：按 W 拍校验字节通道 ----------------
  logic [63:0] ck_awaddr = 0;
  logic [2:0]  ck_awsize = 0;
  logic [7:0]  ck_awlen  = 0;
  logic [1:0]  wr_beat   = 0;
  logic        ck_armed  = 0;
  logic [4:0]  exp_lane  = 5'd0;      // 请求时记录的 lo 通道
  logic [31:0] exp_lo    = 32'd0;     // 请求时记录的 lo 数据
  logic [31:0] exp_hi    = 32'd0;     // 请求时记录的 hi 数据
  logic        exp_valid = 1'b0;
  logic [63:0] req_addr_q = 64'd0;      // ★ 当前 SC 请求地址（判据基准：lo 字地址）
  logic [1:0]  req_sel_q  = 2'd0;       // ★ 当前 SC 请求的字选择（0=仅lo 1=仅hi 2=两者）
  int unsigned sc_strb_bad = 0;       // WSTRB 通道错
  int unsigned sc_lane_bad  = 0;      // 写地址不是请求的 lo/hi 字（地址类缺陷）
  int unsigned sc_sel_bad   = 0;      // 写了未被 sel 选中的字
  int unsigned sc_data_bad  = 0;      // 数据未落在期望字节通道
  int unsigned sc_wr_seen   = 0;      // 观察到的 4B 写笔数（含 2-beat）
  int unsigned sc_wr_total  = 0;      // 观察到的 4B 写拍数

  always @(posedge clk) begin
    if (m_awvalid && m_awready) begin
      ck_awaddr <= m_awaddr; ck_awsize <= m_awsize; ck_awlen <= m_awlen;
      wr_beat <= 2'd0; ck_armed <= 1'b1;
    end
    if (ck_armed && m_wvalid && m_wready) begin
      if (ck_awsize == 3'd2) begin                      // 4 字节写（SC 通路）
        logic [4:0]  lane;
        logic [63:0] addr_beat;
        logic [31:0] exp_stb, exp_dat;
        logic        is_lo, is_hi, sel_now, sel_hit;
        sc_wr_seen  <= sc_wr_seen + ((wr_beat == 2'd0) ? 1 : 0);
        sc_wr_total <= sc_wr_total + 1;
        // ★ 本 W 拍写的 4B 字地址 = AW 起始地址 + 4×拍号
        //   （2-beat 合并时 beat1 = hi 字；单笔模式下 AW 本身就是那个字的地址）
        addr_beat = ck_awaddr + 64'(wr_beat) * 64'd4;
        lane    = addr_beat[4:0];
        is_lo   = (addr_beat == req_addr_q);
        is_hi   = (addr_beat == (req_addr_q + 64'd4));
        sel_now = req_sel_q;
        sel_hit = (is_lo && (sel_now == 2'd0 || sel_now == 2'd2)) ||
                  (is_hi && (sel_now == 2'd1 || sel_now == 2'd2));
        // AXI4（A3.4.1）：4B 字的字节通道 = 该字在 32B 总线内的字节偏移（4B 对齐 ⇒ lane 即偏移）
        exp_stb = sel_hit ? (32'hF << lane) : 32'h0;
        exp_dat = is_lo ? exp_lo : exp_hi;
        if (req_addr_q != 64'd0) begin
          if (!is_lo && !is_hi) begin
            sc_lane_bad <= sc_lane_bad + 1;             // 写到了非请求字（如 +8 偏移类缺陷）
          end else if (!sel_hit) begin
            if (m_wstrb != 32'h0) sc_sel_bad <= sc_sel_bad + 1;   // 写了未被 sel 选中的字
          end else begin
            if (m_wstrb != exp_stb) sc_strb_bad <= sc_strb_bad + 1;
            if (((m_wdata >> (lane * 8)) & 32'hFFFFFFFF) != exp_dat) begin
              sc_data_bad <= sc_data_bad + 1;
              if (sc_data_bad < 4) $display("[mx] SC 数据错：got=%08h exp=%08h lane=%0d awaddr=%h req=%h sel=%0d",
                       ((m_wdata >> (lane * 8)) & 32'hFFFFFFFF), exp_dat, lane, ck_awaddr, req_addr_q, sel_now);
            end
          end
        end
      end
      if (wr_beat >= ck_awlen) begin ck_armed <= 1'b0; wr_beat <= 2'd0; end
      else wr_beat <= wr_beat + 2'd1;
    end
  end

  // ---------------- R 拍监视（ifq 期望剩余拍 vs 实际到达）----------------
  int unsigned rtrace = 0;
  int unsigned rbeat_n = 0;
  always @(posedge clk) begin
    if (m_rvalid && m_rready) begin
      rbeat_n <= rbeat_n + 1;
      // ★2026-10-28 修：原来是 `rtrace < 400`，而 rtrace 是 0/1 的开关，
      //   置 1 后 `1 < 400` 恒真 ⇒ 每拍打印一条，20 ms 打出 50 万条，日志爆炸且拖慢仿真。
      //   本意应是"最多打 400 条"⇒ 用 rbeat_n 限流。
      if (rtrace && (rbeat_n < 400) && (dut.ifq_hbeats == 9'd1))
        $display("[rt] beat%0d ifq_cnt=%0d hbeats=%0d hkind=%0d awlen_seen=%0d",
                 rbeat_n, dut.ifq_cnt, dut.ifq_hbeats, dut.ifq_hkind, dut.m_axi_arlen);
    end
  end

  // ---------------- 主口 R 逐拍 trace ----------------
  bit          mux_trace = 0;
  int unsigned tr_n = 0;
  always @(posedge clk) begin
    if (mux_trace && dut.m_axi_rvalid && dut.m_axi_rready && tr_n < 40) begin
      tr_n <= tr_n + 1;
      $display("[tr] #%0d rlast=%b ifq=%0d hk=%0d hbeats=%0d hlast=%b arvalid=%b arready=%b rd_st=%0d rem=%0d act=%b",
               tr_n, dut.m_axi_rlast, dut.ifq_cnt, dut.ifq_hkind, dut.ifq_hbeats,
               dut.ifq_hlast, dut.m_axi_arvalid, dut.m_axi_arready, dut.rd_st,
               dut.rd_rem_q, dut.rd_active);
    end
  end

  // ---------------- ifq push trace ----------------
  logic [3:0] wp_d = 4'd0;
  int unsigned push_n = 0;
  always @(posedge clk) begin
    if (mux_trace && (dut.ifq_wp != wp_d) && push_n < 30) begin
      push_n <= push_n + 1;
      $display("[push] #%0d wp=%0d kind=%0d beats=%0d lastreq=%b | rem=%0d seg_len=%0d rd_st=%0d sc_act=%b",
               push_n, wp_d, dut.ifq_kind[wp_d], dut.ifq_beats[wp_d], dut.ifq_lastreq[wp_d],
               dut.rd_rem_q, dut.seg_len, dut.rd_st, dut.sc_rd_active);
    end
    wp_d <= dut.ifq_wp;
  end

  // ---------------- 计分板 ----------------
  int unsigned pass = 0, fail = 0;
  task automatic chk(input bit c, input string nm);
    if (c) begin pass++; $display("[mx] %-46s PASS", nm); end
    else   begin fail++; $display("[mx] %-46s FAIL", nm); end
  endtask

  int unsigned gnt_n = 0, done_n = 0, orphan_n = 0;
  always @(posedge clk) begin
    if (out_wr_gnt)  gnt_n  <= gnt_n + 1;
    if (out_wr_done) done_n <= done_n + 1;
    if (m_bvalid && m_bready && (bcnt == 0)) orphan_n <= orphan_n + 1;
  end

  // ---------------- 驱动任务 ----------------
  task automatic do_reset(int n = 5);
    reset_n = 0; repeat (n) @(posedge clk); reset_n = 1; repeat (3) @(posedge clk);
  endtask

  task automatic wait_idle();
    int t = 0;
    while (((dut.rd_st != 0) || (dut.ifq_cnt != 0)) && t < 4000) begin
      @(posedge clk); t++;
    end
    repeat (2) @(posedge clk);
  endtask

  // 读 n 拍，检查每拍数据
  task automatic rd_check_ev(input [63:0] a, input int n);
    int k; bit ok; logic [DATA_W-1:0] exp;
    ev_rd_addr = a; ev_rd_beats = n; ev_rd_req = 1; ok = 1; k = 0;
    while (k < n) begin
      @(posedge clk);
      if (ev_rd_valid) begin
        exp = '0;
        for (int i = 0; i < STB_W; i++) exp[i*8 +: 8] = mem[(a + 64'(k)*32 + 64'(i)) % MEMB];
        if (ev_rd_data !== exp) ok = 0;
        k++;
        if (k == 1) ev_rd_req = 0;      // 收到第一拍即撤 req（req_hold 语义）
        if (ev_rd_last !== (k == n)) ok = 0;
      end
    end
    ev_rd_req = 0; repeat (2) @(posedge clk);
    chk(ok, $sformatf("EV 读 %0d 拍 @%h 数据/LAST 正确", n, a));
    $display("[mxx] EV   k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt, dut.ifq_hkind);
    wait_idle();
    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("EV 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));
  endtask

  task automatic rd_check_scan(input [63:0] a, input int n);
    int k, tmo = 0; bit ok; logic [DATA_W-1:0] exp;
    scan_rd_addr = a; scan_rd_beats = n; scan_rd_req = 1; ok = 1; k = 0;
    while (k < n && tmo < 4000) begin
      @(posedge clk); tmo++;
      // ★ 合规请求方：收到受理应答即撤请求（电平去重契约：低→高 = 新的一笔）
      if (scan_rd_ack) scan_rd_req = 0;
      if (scan_rd_valid) begin
        exp = '0;
        for (int i = 0; i < STB_W; i++) exp[i*8 +: 8] = mem[(a + 64'(k)*32 + 64'(i)) % MEMB];
        if (scan_rd_data !== exp) ok = 0;
        k++;
        if (scan_rd_last !== (k == n)) ok = 0;
      end
    end
    scan_rd_req = 0; repeat (2) @(posedge clk);
    chk(ok, $sformatf("SCAN 读 %0d 拍 @%h 数据/LAST 正确", n, a));
    $display("[mxx] SCAN k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d hbeats=%0d hlast=%b",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt,
             dut.ifq_hkind, dut.ifq_hbeats, dut.ifq_hlast);
    wait_idle();
    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("SCAN 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));
  endtask

  task automatic rd_check_aps(input [63:0] a, input int bytes);
    int n, k, tmo = 0; bit ok; logic [DATA_W-1:0] exp;
    n = (bytes + 31) / 32;
    aps_rd_addr = a; aps_rd_bytes = bytes[15:0]; aps_rd_req = 1; ok = 1; k = 0;
    while (k < n && tmo < 4000) begin
      @(posedge clk); tmo++;
      if (aps_rd_valid) begin
        exp = '0;
        for (int i = 0; i < STB_W; i++) exp[i*8 +: 8] = mem[(a + 64'(k)*32 + 64'(i)) % MEMB];
        if (aps_rd_data !== exp) ok = 0;
        k++;
        if (k == 1) aps_rd_req = 0;
      end
    end
    aps_rd_req = 0; repeat (2) @(posedge clk);
    chk(ok, $sformatf("APS 读 %0d 字节 @%h 数据正确", bytes, a));
  endtask

  // SC 单笔（读改写）：返回读到的 lo/hi
  task automatic sc_do(input [63:0] a, input [31:0] wlo, input [31:0] whi,
                       input [1:0] sel, input [1:0] tag, output bit ok);
    int t;
    sc_addr = a; sc_req_tag = tag; sc_word_sel[tag*2 +: 2] = sel;
    sc_wdata_lo[tag*32 +: 32] = wlo; sc_wdata_hi[tag*32 +: 32] = whi;
    req_addr_q = a; req_sel_q = sel;          // ★ 判据基准（当前请求的 lo 字地址与字选择）
    exp_lo = wlo; exp_hi = whi;               // ★ 期望写回值（判据用）
    sc_req = 1;
    t = 0;
    while (!sc_gnt && t < 200) begin @(posedge clk); t++; end
    sc_req = 0;
    t = 0;
    while (!sc_done && t < 800) begin @(posedge clk); t++; end
    ok = sc_done && (t < 800);
    if (!ok)
      $display("[scdbg] gnt=%b done=%b req_seen=%b busy=%b rd_active=%b rd_st=%0d ifq=%0d",
               sc_gnt, sc_done, dut.sc_req_seen, dut.sc_busy, dut.sc_rd_active, dut.rd_st, dut.ifq_cnt);
    repeat (2) @(posedge clk);
    req_addr_q = 64'd0;                      // ★ 本笔结束
  endtask

  // OUT 连续写 n 笔（req 保持到 gnt）
  task automatic out_write(input [63:0] a, input int n, input int bl);
    int k, t;
    b_lat = bl;
    for (k = 0; k < n; k++) begin
      out_wr_addr = a + 64'(k)*32;
      out_wr_data = {DATA_W{1'b0}} | (64'hA5A5_0000_0000_0000 + k);
      out_wr_strb = {STB_W{1'b1}};
      out_wr_req = 1; t = 0;
      @(posedge clk);
      while (!out_wr_gnt && t < 400) begin @(posedge clk); t++; end
      out_wr_req = 0;
      @(posedge clk);
    end
    // 等所有 done
    t = 0;
    while ((done_n < gnt_n) && t < 20000) begin @(posedge clk); t++; end
  endtask

  // 连续写：out_wr_req 始终为高（量化器的真实行为），只换 addr/data
  task automatic out_write_cont(input [63:0] a, input int n, input int bl);
    int k, t;
    b_lat = bl; k = 0;
    out_wr_addr = a; out_wr_data = 64'hC0DE_0000_0000_0000; out_wr_strb = {STB_W{1'b1}};
    out_wr_req = 1'b1;
    t = 0;
    while ((k < n) && (t < 20000)) begin
      @(posedge clk); t++;
      if (out_wr_gnt) begin
        k++;
        out_wr_addr = a + 64'(k) * 32;
        out_wr_data = 64'hC0DE_0000_0000_0000 + k;
      end
    end
    out_wr_req = 1'b0;
    t = 0;
    while ((done_n < gnt_n) && (t < 40000)) begin @(posedge clk); t++; end
  endtask

  // 连续 SC 请求（地址 lane 不断变化）—— 复现"全局 sc_lane_q 被后续请求覆盖"
  task automatic sc_stream(input int n);
    int i, t;
    int unsigned tidx;
    for (i = 0; i < n; i++) begin
      sc_addr      = 64'h0000_1000 + 64'(i) * 64'd8;   // lane: 0,8,16,24 循环
      sc_req_tag   = 2'(i % 4);
      sc_word_sel  = '0;                              // 本流固定 sel=0（仅 lo）
      sc_wdata_lo  = '0;
      sc_wdata_hi  = '0;
      tidx = (i % 4) * 32;                            // ★ 用 32bit 索引（位选下标是自决定的，2bit 表达式会被截断）
      sc_wdata_lo[tidx +: 32] = 32'hA5C3_0000 + 32'(i);   // lo 字（按 tag 槽位：mux 按 tag 取写回值）
      sc_wdata_hi[tidx +: 32] = 32'h5A3C_0000 + 32'(i);   // hi 字（按 tag 槽位）
      exp_lane     = sc_addr[4:0];
      exp_lo       = 32'hA5C3_0000 + 32'(i);
      exp_hi       = 32'h5A3C_0000 + 32'(i);
      exp_valid    = 1'b1;
      req_addr_q   = sc_addr;                 // ★ 判据基准
      req_sel_q    = 2'd0;                    // ★ 与 sc_word_sel='0 一致（仅 lo）
      sc_req = 1'b1;
      t = 0;
      while (!sc_gnt && t < 200) begin @(posedge clk); t++; end
      // ★ 必须撤销 sc_req：mux 的 sc_req_seen 只在 !sc_req 时清，否则后续请求永不授权
      sc_req = 1'b0;
      @(posedge clk);          // 至少一个低拍，让 sc_req_seen 清掉
      t = 0;
      while (dut.sc_busy && t < 400) begin @(posedge clk); t++; end   // 等上一笔 RMW 结束
      req_addr_q = 64'd0;      // ★ 本笔结束
    end
    sc_req = 1'b0;
    t = 0;
    while (t < 4000) begin @(posedge clk); t++; end
  endtask

  // ---------------- 主流程 ----------------
  initial begin
    if ($value$plusargs("B_LAT=%d", b_lat)) ;
    if ($value$plusargs("R_LAT=%d", r_lat)) ;
    if ($value$plusargs("SEED=%d",  seed))  ;
    $display("[mx] mux 自测开始 (b_lat=%0d r_lat=%0d)", b_lat, r_lat);

    do_reset();

    // T1 EV
    wait_idle();
    rd_check_ev(64'h100, 1);
    wait_idle();
    rd_check_ev(64'h140, 1);   // EV 段长固定 1 beat（设计约束）

    // T2 SCAN：32 拍，起始 0xFF0 → 恰好跨 4KB 边界（多段续传关键用例）
    wait_idle();
    rtrace = 1; rbeat_n = 0;
    mux_trace = 1; tr_n = 0;
    rd_check_scan(64'hF00, 32);
    wait_idle();
    rd_check_scan(64'h2000, 32);

    // T3 APS：120 拍（LDR 行读形态，stride=3840）
    wait_idle();
    rd_check_aps(64'h3000, 3840);

    // T4 SC 单笔（sel=仅 lo）：lo 字必须落在请求地址上，hi 字不得被写
    begin
      bit ok1; int t;
      wait_idle();
      sc_do(64'h400, 32'h1122_3344, 32'h5566_7788, 2'b00, 2'd0, ok1);
      @(posedge clk);
      chk(ok1, "SC 单笔：gnt/done 完成");
      // 4 字节已写回（lo 字 @0x400）
      chk((mem[64'h400] == 8'h44) && (mem[64'h401] == 8'h33) &&
          (mem[64'h402] == 8'h22) && (mem[64'h403] == 8'h11), "SC 单笔：lo 写回字节正确");
      chk((mem[64'h404] != 8'h88) && (mem[64'h405] != 8'h77) &&
          (mem[64'h406] != 8'h66) && (mem[64'h407] != 8'h55), "SC 单笔：sel=仅lo ⇒ hi 字未被写");
    end

    // T5 SC：hi 字（sel=仅 hi）必须落在请求地址 +4（与 2-beat/单笔两种实现无关）
    begin
      bit ok2;
      wait_idle();
      sc_do(64'h500, 32'hAAAA_AAAA, 32'hBBBB_BBBB, 2'b01, 2'd1, ok2);
      @(posedge clk);
      chk(ok2, "SC hi 字：gnt/done 完成");
      chk((mem[64'h504] == 8'hBB) && (mem[64'h505] == 8'hBB) &&
          (mem[64'h506] == 8'hBB) && (mem[64'h507] == 8'hBB), "SC hi 字：落在请求地址 +4");
      chk((mem[64'h500] != 8'hAA) && (mem[64'h501] != 8'hAA), "SC hi 字：sel=仅hi ⇒ lo 字未被写");
    end

    mux_trace = 0;
    // T6 OUT 写 64 笔（B 延迟 1）
    begin
      int g0, d0;
      g0 = gnt_n; d0 = done_n;
      out_write(64'h8000, 64, 1);
      chk((gnt_n - g0) == 64, $sformatf("OUT 写 64 笔：gnt=%0d", gnt_n - g0));
      chk((done_n - d0) == 64, $sformatf("OUT 写 64 笔：done=%0d", done_n - d0));
    end

    // T6b 连续写 32 笔（req 从不撤销 —— 复现量化器行为，查孤儿 B）
    begin
      int g0, d0, e0;
      g0 = gnt_n; d0 = done_n; e0 = axi_err_code;
      wait_idle();
      out_write_cont(64'hC000, 32, 1);
      chk((gnt_n - g0) == 32, $sformatf("连续写 32 笔：gnt=%0d", gnt_n - g0));
      chk((done_n - d0) == 32, $sformatf("连续写 32 笔：done=%0d", done_n - d0));
      chk(axi_err_code == e0, $sformatf("连续写：无 AXI 错误（err=%0d sub=0x%08x）", axi_err_code, axi_err_sub));
    end

    // T7 OUT 写 32 笔（B 延迟 32，压 wr_fifo/owner）
    begin
      int g0, d0;
      g0 = gnt_n; d0 = done_n;
      out_write(64'h9000, 32, 32);
      chk((gnt_n - g0) == 32, $sformatf("OUT 写 32 笔(B=32)：gnt=%0d", gnt_n - g0));
      chk((done_n - d0) == 32, $sformatf("OUT 写 32 笔(B=32)：done=%0d", done_n - d0));
    end
    b_lat = 1;

    // T8 随机撤 ready
    rnd_ready = 1;
    wait_idle();
    rtrace = 1; rbeat_n = 0;
    mux_trace = 1; tr_n = 0;
    rd_check_scan(64'hF00, 32);
    begin
      int g0, d0;
      g0 = gnt_n; d0 = done_n;
      out_write(64'hA000, 16, 4);
      chk((gnt_n - g0) == 16 && (done_n - d0) == 16,
          $sformatf("随机 ready：OUT 16 笔 gnt=%0d done=%0d", gnt_n - g0, done_n - d0));
    end
    rnd_ready = 0;

    // T7b SC 连续请求：WSTRB 必须与各自地址的 lane 一致
    begin
      int b0, w0, w1, l0, d0, s0;
      b0 = sc_strb_bad; w0 = sc_wr_seen; w1 = sc_wr_total; l0 = sc_lane_bad; d0 = sc_data_bad; s0 = sc_sel_bad;
      wait_idle();
      sc_stream(48);
      chk((sc_wr_seen - w0) > 0, $sformatf("SC 连续请求：观察到 %0d 笔 4B 写", sc_wr_seen - w0));
      chk((sc_strb_bad - b0) == 0,
          $sformatf("SC 连续请求：WSTRB 通道错位 %0d 次（应 0）", sc_strb_bad - b0));
      chk((sc_wr_total - w1) > 0, $sformatf("SC 连续请求：观察到 %0d 笔 4B 写（样本非空）", sc_wr_total - w1));
      chk((sc_lane_bad - l0) == 0,
          $sformatf("SC 连续请求：写地址不是请求的 lo/hi 字 %0d 次（应 0）", sc_lane_bad - l0));
      chk((sc_sel_bad - s0) == 0,
          $sformatf("SC 连续请求：写了未被 sel 选中的字 %0d 次（应 0）", sc_sel_bad - s0));
      chk((sc_data_bad - d0) == 0,
          $sformatf("SC 连续请求：数据未落在期望字节通道 %0d 次（应 0）", sc_data_bad - d0));
    end

    // 全局判据
    chk(axi_err_code == 4'd0, $sformatf("axi_err_code == 0（实际 %0d）", axi_err_code));
    chk(orphan_n == 0, $sformatf("无孤儿 B（实际 %0d）", orphan_n));
    chk(gnt_n == done_n, $sformatf("gnt==done（gnt=%0d done=%0d）", gnt_n, done_n));

    $display("[mx] SUMMARY pass=%0d fail=%0d", pass, fail);
    $finish;
  end

  initial begin
    #20_000_000;
    $display("[mx] TIMEOUT (20 ms)  pass=%0d fail=%0d  gnt=%0d done=%0d err=%0d",
             pass, fail, gnt_n, done_n, axi_err_code);
    $finish;
  end
endmodule
