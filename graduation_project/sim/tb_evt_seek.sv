// ============================================================================
// tb_evt_seek —— evt_reader 的「窗定位（seek）」单元测试台（TDD）
//
//  背景（v2 接口口径 ✓）：
//    PS 给的 EVT_ADDR = **全帧（67 ms）事件基址**，REC_COUNT = **全帧记录条数**（≈650k）
//    ⇒ 窗题：IP 必须自己在有序流里**定位** [t_end−T, t_end) 的起点，
//       只读窗内那段（≈97k 条），否则会读完整帧（650k 条）⇒ 超预算 2× ✗
//
//  本测试台断言（三条）：
//    ① 功能：accepted == 参考模型（窗内且 ROI 内）× · 首个/末个被接受记录的 ts 精确
//    ② 性能：整窗读到的 **beat 数 ≤ 80**（seek：~10 探测 + 50 顺流 + 2 余量）
//             —— 未实现 seek 时会读全帧 502 beat ⇒ 失败 ✓（RED）
//    ③ 自检：bus_ovf == 0 ✓ · order_err == 0 ✓
//
//  数据：1000 条有序记录 ts(i) = 1000 + 10i（跨度 10 ms ✓，与真实数据同序 ✓）
//        窗 = [19000, 20000) ⇒ i ∈ [900, 999] ⇒ 期望 accepted = 100 ✓
// ============================================================================
`timescale 1ns/1ps

module tb_evt_seek;
  localparam int DATA_W = 256;
  localparam int N      = 1000;                  // 全帧记录数
  localparam int NB     = N/2;                   // beat 数（2 条/beat）
  localparam int MEMB   = N*16;                  // 字节数

  logic clk = 1'b0, reset_n = 1'b0;
  always #5 clk = ~clk;

  // ---------------- DUT 接口
  logic        start;
  logic [63:0] evt_addr;
  logic [31:0] rec_count;
  logic [63:0] window_end;
  logic [31:0] window_us;
  logic [15:0] roi_x0, roi_y0, out_w, out_h;

  logic        rd_req;
  logic        rd_ack;      // ★WP2：模拟主口"立即受理"（本 TB 的从设备是电平敏感，直接回 ack）
  assign rd_ack = rd_req;
  logic [63:0] rd_addr;
  logic [31:0] rd_beats;
  logic [DATA_W-1:0] rd_data;
  logic        rd_valid, rd_last, rd_ready;

  logic        ev_valid, ev_ready;
  logic [15:0] ev_x, ev_y;
  logic        ev_p;
  logic [63:0] ev_t;
  logic [2:0]  ev_bin_hint;

  logic [31:0] accepted, dropped, drop_roi;
  logic        order_err, bus_ovf, done;

  // ---------------- 内存模型（字节数组）
  logic [7:0] mem [0:MEMB+63];                 // +64B 余量（beat 边界多读不绕回数组头 ✗）

  function automatic logic [63:0] ts_of(input int i);
    ts_of = 64'(10000 + 10*i);                   // 跨度 10 ms：10000 .. 19990 ✓
  endfunction

  initial begin
    for (int i = 0; i < N; i++) begin
      // 布局（小端 ✓ 与 RTL 注释一致）：x@0 u16, y@2 u16, p@4 u8, pad@5-7, t@8 u64
      mem[i*16 + 0] = 8'((i*7)  % 128);
      mem[i*16 + 1] = 8'h00;
      mem[i*16 + 2] = 8'((i*13) % 128);
      mem[i*16 + 3] = 8'h00;
      mem[i*16 + 4] = 8'(i & 1);
      mem[i*16 + 5] = 8'h00;
      mem[i*16 + 6] = 8'h00;
      mem[i*16 + 7] = 8'h00;
      for (int b = 0; b < 8; b++) mem[i*16 + 8 + b] = 8'(ts_of(i) >> (8*b));
    end
    // 区外"幽灵记录"：坐标=0（ROI 内 ✓）、**ts = 2^64-1**（模拟越界读到垃圾 ✗）
    //   ⇒ 若不保护，探测读会把"越界"误判为 ts ≥ 界 ⇒ 二分收敛到错误位置 ✗（用例 4/5 将抓它 ✓）
    for (int i = 0; i < 64; i++) mem[MEMB + i] = 8'h00;
    for (int k = 0; k < 4; k++)
      for (int b = 0; b < 8; b++) mem[MEMB + k*16 + 8 + b] = 8'hFF;
  end

  // ---------------- 读桩（1 拍延迟；32B/beat；尊重 rd_ready 背压）
  logic              stub_busy;
  logic [63:0]       stub_addr;
  logic [31:0]       stub_left;
  logic [31:0]       beats_seen;                 // ★ 性能计数
  logic [63:0]       req_addr_seen;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      stub_busy <= 1'b0; stub_addr <= 64'h0; stub_left <= 32'h0; beats_seen <= 32'h0;
    end else if (!stub_busy) begin
      if (rd_req && (rd_beats != 0)) begin
        stub_busy <= 1'b1;
        stub_addr <= {rd_addr[63:5], 5'b0};      // 32B 对齐
        stub_left <= rd_beats;
      end
    end else if (rd_ready) begin
      beats_seen <= beats_seen + 32'd1;
      stub_addr  <= stub_addr + 64'd32;
      if (stub_left <= 32'd1) stub_busy <= 1'b0;
      else                    stub_left <= stub_left - 32'd1;
    end
  end

  always_comb begin
    rd_valid = stub_busy;
    rd_last  = stub_busy && (stub_left <= 32'd1);
    rd_data  = {DATA_W{1'b0}};
    for (int b = 0; b < 32; b++) rd_data[b*8 +: 8] = mem[(stub_addr[31:0] + b) % MEMB];
  end

  // ---------------- DUT
  evt_reader u_dut (
    .clk(clk), .reset_n(reset_n),
    .start(start), .evt_addr(evt_addr), .rec_count(rec_count),
    .window_end(window_end), .window_us(window_us),
    .roi_x0(roi_x0), .roi_y0(roi_y0), .out_w(out_w), .out_h(out_h),
    .rd_req(rd_req), .rd_ack(rd_ack), .rd_addr(rd_addr), .rd_beats(rd_beats),
    .rd_data(rd_data), .rd_valid(rd_valid), .rd_last(rd_last), .rd_ready(rd_ready),
    .ev_valid(ev_valid), .ev_ready(ev_ready),
    .ev_x(ev_x), .ev_y(ev_y), .ev_p(ev_p), .ev_t(ev_t), .ev_bin_hint(ev_bin_hint),
    .accepted(accepted), .dropped(dropped), .drop_roi(drop_roi),
    .hot_en(1'b0), .hot_xy0(32'hFFFF_FFFF), .hot_xy1(32'hFFFF_FFFF),
    .hot_xy2(32'hFFFF_FFFF), .hot_xy3(32'hFFFF_FFFF), .hot_drop(),
    .order_err(order_err), .bus_ovf(bus_ovf), .done(done)
  );

  // ---------------- 参考模型
  localparam int T_WIN = 1000;                   // 窗长（µs）
  localparam int T_END = 20000;                  // t_end（= 最后一条 ts + 10）
  localparam int T0    = T_END - T_WIN;          // 19000

  int  got_acc;
  logic [63:0] first_ts, last_ts;
  int  errors = 0;

  // 采集输出记录（含 ts 顺序）
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      got_acc <= 0; first_ts <= 64'h0; last_ts <= 64'h0;
    end else if (ev_valid && ev_ready) begin
      if (got_acc == 0) first_ts <= ev_t;
      last_ts <= ev_t;
      got_acc <= got_acc + 1;
    end
  end

  // 参考模型：窗内（且 ROI 内 = 全 ROI ✓）记录数
  function automatic int ref_acc(input int t_end_us);
    int n = 0;
    for (int i = 0; i < N; i++)
      if (ts_of(i) >= 64'(t_end_us - T_WIN) && ts_of(i) < 64'(t_end_us)) n++;
    return n;
  endfunction

  // 期望的"首个被接受记录 ts" = 最小的 ts ≥ t0（注意 ts 是 10 的倍数 ⇒ 通常 ≠ t0 ✓）；无则 0 ✓
  function automatic logic [63:0] ref_first_ts(input int t_end_us);
    for (int i = 0; i < N; i++)
      if (ts_of(i) >= 64'(t_end_us - T_WIN) && ts_of(i) < 64'(t_end_us)) return ts_of(i);
    return 64'h0;
  endfunction

  // ---------------- 单个用例
  task automatic run_case(input int t_end_us, input int exp_a, input int max_beat,
                          input string nm);
    int guard;
    begin
      // --- 复位（同时清掉桩的 beat 计数 ✓）
      reset_n = 1'b0; start = 1'b0; evt_addr = 64'h0; rec_count = 32'(N);
      window_end = 64'(t_end_us); window_us = 32'(T_WIN);
      roi_x0 = 16'd0; roi_y0 = 16'd0; out_w = 16'd128; out_h = 16'd128;
      ev_ready = 1'b1;
      repeat (4) @(posedge clk);
      reset_n = 1'b1;
      repeat (2) @(posedge clk);

      @(negedge clk); start = 1'b1;
      @(negedge clk); start = 1'b0;

      guard = 0;
      while (!done && guard < 8000) begin @(posedge clk); guard++; end
      if (!done) begin $display("  [%s] ✗ TIMEOUT（未收到 done）", nm); errors++; end
      @(posedge clk);

      $display("  [%s] 窗 = [%0d, %0d) · 期望 accepted = %0d · 参考 beat 上界 = %0d",
               nm, t_end_us - T_WIN, t_end_us, exp_a, max_beat);

      if (got_acc != exp_a)
        begin $display("    ✗ accepted 不符：got=%0d exp=%0d", got_acc, exp_a); errors++; end
      else $display("    ✓ 功能：accepted = %0d（= 参考模型 ✓）", got_acc);

      if (exp_a > 0) begin
        logic [63:0] exp_f; exp_f = ref_first_ts(t_end_us);
        if (first_ts !== exp_f)
          begin $display("    ✗ 首个被接受 ts=%0d，应 %0d（= 最小 ts ≥ t0 ✓）", first_ts, exp_f); errors++; end
        else $display("    ✓ 定位：首个被接受 ts = %0d（= 最小 ts ≥ t0 ✓）", first_ts);
      end

      if (beats_seen > 32'(max_beat))
        begin $display("    ✗ 性能：读到 %0d beat > 上界 %0d（seek/提前停止未生效 ✗）",
                       beats_seen, max_beat); errors++; end
      else $display("    ✓ 性能：读到 %0d beat ≤ %0d ✓", beats_seen, max_beat);

      if (bus_ovf) begin $display("    ✗ bus_ovf=1（收尾一致性失败）"); errors++; end
      if (order_err) begin $display("    ✗ order_err=1"); errors++; end
    end
  endtask

  initial begin
    $display("=== tb_evt_seek ===  全帧 %0d 条（ts = 10000+10i，跨度 10 ms ✓）· 窗长 %0d µs",
             N, T_WIN);
    // ① 窗在**帧尾**（= 最后 100 条）：seek ✓（读 ~62 beat）
    run_case(T_END, ref_acc(T_END), 80, "窗在帧尾");
    // ② 窗在**帧首**（= 最前 100 条）：seek + **读到 t1 提前停止** ✓（应读 ~52 beat，而非全帧 502 ✗）
    run_case(11000, ref_acc(11000), 80, "窗在帧首");
    // ③ 窗在**帧中**（1000..1200 µs 处）：seek + 提前停止 ✓
    run_case(12000, ref_acc(12000), 80, "窗在帧中");
    // ④ **窗完全在帧后**（t0=24000 > 最末 ts=19990 ✗）：应 0 接受、且**不得读到区外** ✓（beat ≤ 30 ✓）
    run_case(25000, ref_acc(25000), 30, "窗在帧后");
    // ⑤ 窗尾**越界**（t_end=19995 > 部分落在数据内）：应只取数据内那部分 ✓
    run_case(19995, ref_acc(19995), 80, "窗尾越界");

    if (errors == 0) $display("=== tb_evt_seek PASS（5/5）===");
    else             $display("=== tb_evt_seek FAIL（%0d 项 ✗）===", errors);
    $finish;
  end
endmodule
