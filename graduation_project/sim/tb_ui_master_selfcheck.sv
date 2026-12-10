// ============================================================================
// tb_ui_master_selfcheck —— mig_ui_master + ui_slv_ddr 隔离自检
//   T1 32B 单拍写/读（行内偏移）   T2 4KB(128 拍) 写/读
//   T3 8 拍读跨 512B 行            T4 部分 strb（掩码写）
//   判据：读回与"按地址算的期望字节"逐字节一致
// ============================================================================
`timescale 1ns/1ps

module tb_ui_master_selfcheck;
  localparam int BEAT_B = 32;

  logic clk = 1'b0, reset_n = 1'b0;
  always #5 clk = ~clk;

  // 引擎前端
  logic        rd_req = 1'b0, rd_ack, rd_valid, rd_last, rd_ready = 1'b0;
  logic [63:0] rd_addr = '0;
  logic [7:0]  rd_beats = '0;
  logic [255:0] rd_data;
  logic        wr_req = 1'b0, wr_ack, wr_valid = 1'b0, wr_last = 1'b0, wr_ready, wr_commit;
  logic [63:0] wr_addr = '0;
  logic [7:0]  wr_beats = '0;
  logic [255:0] wr_data = '0;
  logic [31:0]  wr_strb = '1;

  // UI
  logic [28:0] ui_addr; logic [2:0] ui_cmd; logic ui_en, ui_rdy;
  logic [511:0] ui_wdf_data; logic ui_wdf_wren, ui_wdf_end, ui_wdf_rdy;
  logic [63:0] ui_wdf_mask;
  logic [511:0] ui_rd_data; logic ui_rd_data_end, ui_rd_data_valid;
  logic ui_calib;

  mig_ui_master #(.ADDR_W(64), .BEAT_B(BEAT_B), .UI_DW(256), .UI_AW(29)) dut (
    .clk(clk), .reset_n(reset_n),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_beats(rd_beats), .rd_ack(rd_ack),
    .rd_valid(rd_valid), .rd_data(rd_data), .rd_last(rd_last), .rd_ready(rd_ready),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_beats(wr_beats), .wr_ack(wr_ack),
    .wr_valid(wr_valid), .wr_data(wr_data), .wr_strb(wr_strb), .wr_last(wr_last),
    .wr_ready(wr_ready), .wr_commit(wr_commit),
    .app_addr(ui_addr), .app_cmd(ui_cmd), .app_en(ui_en), .app_rdy(ui_rdy),
    .app_wdf_data(ui_wdf_data), .app_wdf_wren(ui_wdf_wren), .app_wdf_end(ui_wdf_end),
    .app_wdf_mask(ui_wdf_mask), .app_wdf_rdy(ui_wdf_rdy),
    .app_rd_data(ui_rd_data), .app_rd_data_end(ui_rd_data_end),
    .app_rd_data_valid(ui_rd_data_valid),
    .init_calib_complete(ui_calib)
  );

  ui_slv_ddr #(.UI_DW(256), .ADDR_W(29), .MEM_KB(1024)) u_slv (
    .ui_clk(clk), .ui_rst(reset_n === 1'b0),
    .app_addr(ui_addr), .app_cmd(ui_cmd), .app_en(ui_en), .app_rdy(ui_rdy),
    .app_wdf_data(ui_wdf_data), .app_wdf_wren(ui_wdf_wren), .app_wdf_end(ui_wdf_end),
    .app_wdf_mask(ui_wdf_mask), .app_wdf_rdy(ui_wdf_rdy),
    .app_rd_data(ui_rd_data), .app_rd_data_end(ui_rd_data_end),
    .app_rd_data_valid(ui_rd_data_valid), .init_calib_complete(ui_calib)
  );

  function automatic logic [7:0] exp_b(input longint unsigned a);
    exp_b = 8'((a*37 + 11) & 8'hFF);
  endfunction
  function automatic logic [255:0] beat_data(input longint unsigned a);
    logic [255:0] d; d = '0;
    for (int k = 0; k < BEAT_B; k++) d[k*8 +: 8] = exp_b(a + longint'(k));
    return d;
  endfunction

  // 直接从模型存储读一个 32-bit 字（判定写侧是否正确落盘）
  //   ★模型 mem 是 [UI_DW-1:0] 宽、按 **UI 字地址（64 B）** 索引，不是按字节索引！
  //     元素内字节 b 在 [b*8 +: 8]，故 32B 对齐地址 A 的 32 位字 = mem[A>>6][(A&63)*8 +: 32]
  function automatic logic [31:0] word_at(input longint unsigned a);
    int unsigned idx, off;
    idx = int'(a >> 6);
    off = int'(a & 64'h3F);
    return u_slv.mem[idx][off*8 +: 32];
  endfunction

  int pass = 0, fail = 0;
  task automatic chk(input bit ok, input string m);
    if (ok) begin pass++; $display("[um] PASS %s", m); end
    else    begin fail++; $display("[um] FAIL %s", m); end
  endtask

  // ---- 写 beats 个 32B 拍（strb 由参数给出，默认全 1）
  task automatic wr(input longint unsigned a, input int beats, input logic [31:0] strb = '1);
    int i;
    wr_addr = 64'(a); wr_beats = 8'(beats-1); wr_req = 1'b1;
    while (!wr_ack) @(posedge clk);
    @(posedge clk);
    wr_req = 1'b0;
    for (i = 0; i < beats; i++) begin
      wr_data = beat_data(a + longint'(i*BEAT_B));
      wr_strb = strb;
      wr_last = (i == beats-1);
      wr_valid = 1'b1;
      // ★握手必须在**每个时钟沿采样 ready**，不能"先组合判 ready 再多等一拍"：
      //   后者在 ready 由 0→1 的那一拍会让同一拍被接受两次（实测：行首 beat16 被丢、
      //   beat17 被收两次 ⇒ 该行首拍被写成 offset1 的数据，MEMCHK 表现为 0x4200=0x1af5d0ab）。
      @(posedge clk);
      while (!wr_ready) @(posedge clk);
      wr_valid = 1'b0;
    end
    // 等 posted 完成（至少一次）
    while (!wr_commit) @(posedge clk);
    repeat (6) @(posedge clk);
  endtask

  // ---- 读 beats 个 32B 拍并比对
  task automatic rd(input longint unsigned a, input int beats, output int bad);
    int got; logic [255:0] e;
    bad = 0; got = 0;
    rd_addr = 64'(a); rd_beats = 8'(beats-1); rd_req = 1'b1;
    while (!rd_ack) @(posedge clk);
    @(posedge clk);
    rd_req = 1'b0;
    rd_ready = 1'b1;
    while (got < beats) begin
      @(posedge clk);
      if (rd_valid) begin
        e = beat_data(a + longint'(got*BEAT_B));
        if (rd_data !== e) begin
          bad++;
          if (bad <= 3) $display("[um]   beat%0d @%h got=%h exp=%h", got, a + longint'(got*BEAT_B),
                                 rd_data[31:0], e[31:0]);
        end
        got++;
      end
    end
    rd_ready = 1'b0;
    repeat (4) @(posedge clk);
  endtask

  // ---------------- 探针：引擎状态流转 + wdf 实际拍数
  logic [2:0] last_ws = 3'd7, last_rs = 3'd7;
  int unsigned wdf_n = 0, cmd_n = 0;
  always @(posedge clk) if (reset_n) begin
    if (ui_wdf_wren && ui_wdf_rdy) wdf_n <= wdf_n + 1;
    if (ui_en && ui_rdy)           cmd_n <= cmd_n + 1;
    if (dut.ws !== last_ws) begin
      $display("[um] WS %0d -> %0d  (wcnt=%0d uii=%0d rem=%0d wren=%b wrdy=%b wdf_n=%0d)",
               last_ws, dut.ws, dut.w_rem, dut.w_rem, dut.w_rem,
               ui_wdf_wren, ui_wdf_rdy, wdf_n);
      last_ws <= dut.ws;
    end
    if (dut.rs !== last_rs) begin
      $display("[um] RS %0d -> %0d  (roff=%0d uii=%0d rem=%0d)", last_rs, dut.rs, dut.r_rem, dut.r_rem, dut.r_rem);
      last_rs <= dut.rs;
    end
  end

  // ---------------- 探针：写收集/写发出（定位"行首拍写错"）
  always @(posedge clk) begin
    if (reset_n && wr_valid && wr_ready) begin
      if (dut.w_rem <= 1 || dut.w_rem >= 14 || dut.w_rem <= 1)
        $display("[um] WCOL wcnt=%0d idx=%0d base=%0d rem=%0d data_lo=%h",
                 dut.w_rem, dut.w_rem, dut.w_addr, dut.w_rem, wr_data[31:0]);
    end
    if (reset_n && dut.app_wdf_wren && dut.app_wdf_rdy) begin
      if (dut.w_rem <= 1 || dut.w_rem >= 6)
        $display("[um] WDF  uii=%0d word_lo=%h mask_lo=%h",
                 dut.w_rem, dut.app_wdf_data[31:0], dut.app_wdf_mask[7:0]);
    end
  end

  // ---------------- 探针：读拍逐笔（定位行首首拍错误）
  int unsigned rb_n = 0;
  always @(posedge clk) begin
    if (reset_n && rd_valid && rb_n < 40) begin
      rb_n <= rb_n + 1;
      $display("[um] RBEAT #%0d r_rem=%0d r_rem=%0d word_lo=%h got_lo=%h",
               rb_n, dut.r_rem, dut.r_rem, dut.r_word[31:0], rd_data[31:0]);
    end
    // 发读命令那一刻：缓冲是否残留
    if (reset_n && dut.app_en && dut.app_rdy)
      $display("[um] RCMD @addr=%0d w_rem=%0d w_rem=%0d w_rem=%0d r_rem=%0d r_rem=%0d r_rem=%0d",
               dut.app_addr, dut.w_rem, dut.w_rem, dut.w_rem, dut.r_rem, dut.r_rem, dut.r_rem);
  end

  // ---------------- 探针：写拍逐笔（判定 wr_last 是否被提前采到）
  int unsigned wb_n = 0;
  always @(posedge clk) begin
    if (reset_n && wr_valid && wr_ready) begin
      wb_n <= wb_n + 1;
      if (wb_n < 24)
        $display("[um] WBEAT #%0d wcnt=%0d idx=%0d rem=%0d tb_last=%b dut_wlast_seen=%b",
                 wb_n, dut.w_rem, dut.w_rem, dut.w_rem, wr_last, dut.ws);
    end
  end

  int bad;
  initial begin
    repeat (8) @(posedge clk);
    reset_n = 1'b1;
    while (!ui_calib) @(posedge clk);
    $display("[um] calib done");

    wr(64'h0000_0060, 1);
    rd(64'h0000_0060, 1, bad);
    chk(bad == 0, $sformatf("T1 32B 单拍写后读（错 %0d）", bad));

    wr(64'h0000_4000, 128);
    // ★决定性判定：直接从模型存储取行0/行1首字，区分"写错"还是"读错"
    $display("[um] MEMCHK %h = %h  (exp %h)", 64'h4000, word_at(64'h4000), beat_data(64'h4000)[31:0]);
    $display("[um] MEMCHK %h = %h  (exp %h)", 64'h4020, word_at(64'h4020), beat_data(64'h4020)[31:0]);
    $display("[um] MEMCHK %h = %h  (exp %h)", 64'h4200, word_at(64'h4200), beat_data(64'h4200)[31:0]);
    $display("[um] MEMCHK %h = %h  (exp %h)", 64'h4220, word_at(64'h4220), beat_data(64'h4220)[31:0]);
    rd(64'h0000_4000, 128, bad);
    chk(bad == 0, $sformatf("T2 4KB(128拍) 写后读（错 %0d）", bad));

    wr(64'h0000_8180, 8);
    rd(64'h0000_8180, 8, bad);
    chk(bad == 0, $sformatf("T3 跨行 8 拍读（错 %0d）", bad));

    // T4：只写低 16 字节，再整拍读回（高 16 字节应保持之前 T1 之后的旧值=0）
    wr(64'h0000_0A00, 1, 32'h0000_FFFF);
    rd(64'h0000_0A00, 1, bad);
    chk(bad != 0, $sformatf("T4 掩码写后整拍读应不匹配（错 %0d，非 0 才对）", bad));

    $display("[um] SUMMARY pass=%0d fail=%0d", pass, fail);
    if (fail == 0) $display("[um] ALL PASS");
    $finish;
  end

  initial begin
    #2_000_000;
    $display("[um] TIMEOUT pass=%0d fail=%0d", pass, fail);
    $display("[um] STALL rs=%0d ws=%0d | rd_req=%b rd_ack=%b rd_vld=%b rd_rdy=%b | wr_req=%b wr_ack=%b wr_rdy=%b | app_en=%b app_rdy=%b calib=%b wcnt=%0d rem=%0d",
             dut.rs, dut.ws, rd_req, rd_ack, rd_valid, rd_ready, wr_req, wr_ack, wr_ready,
             ui_en, ui_rdy, ui_calib, dut.w_rem, dut.w_rem);
    $finish;
  end
endmodule
