// =============================================================================
// tb_dm_cmd.sv —— ★实证校验 AXI DataMover 72 bit 命令字的位域★
//
// 为什么必须实测：命令字写错不会报错，只会**静默传错字节数**
//   （BTT 位置错 ⇒ 长度错；SADDR 错 ⇒ 读错地址）。文档与记忆都不可靠。
//
// 做法：例化真实的 dm256（官方 axi_datamover v5.1 行为模型，未加密）
//       → 发命令 → 观察它发出的 AXI AR 与 m_axis 流 → 与期望比对
//
// 判据：T1 SADDR 位域 / T2 BTT 位域+beat 数 / T3 BTT 高位被忽略
//       T4 burst 上限 64 拍 / T5 EOF 位域 / T6 TAG 不影响行为
// =============================================================================
`timescale 1ns/1ps

module tb_dm_cmd;

  logic clk = 1'b0, rstn = 1'b0;
  always #5 clk = ~clk;

  // ---- 命令字位域（候选，依据 dm256 源码常量）----
  //   BASE_CMD_WIDTH=32 → CMD_ADDR_LS_INDEX=32（SADDR[63:32]）
  //   CMD_EOF_INDEX=BASE_CMD_WIDTH-2=30 ; CMD_TYPE_INDEX=23
  //   CMD_TAG_LS_INDEX=C_ADDR_WIDTH+BASE_CMD_WIDTH=64（TAG[67:64]）
  //   CMD_BTT_LS_INDEX=0, CMD_BTT_WIDTH=C_BTT_USED=16（BTT[15:0]）
  localparam int BTT_LSB=0, BTT_MSB=15, TYPE_BIT=23, EOF_BIT=30;
  localparam int ADDR_LSB=32, ADDR_MSB=63, TAG_LSB=64, TAG_MSB=67;

  function automatic logic [71:0] mk_cmd(
      input logic [31:0] addr, input logic [15:0] btt, input logic [3:0] tag,
      input logic eof, input logic noise_b20);
    logic [71:0] c;
    c = '0;
    c[BTT_MSB:BTT_LSB]   = btt;
    c[TYPE_BIT]          = 1'b0;
    c[EOF_BIT]           = eof;
    c[ADDR_MSB:ADDR_LSB] = addr;
    c[TAG_MSB:TAG_LSB]   = tag;
    if (noise_b20) c[20] = 1'b1;
    return c;
  endfunction

  logic        cmd_tvalid, cmd_tready;
  logic [71:0] cmd_tdata;
  logic [31:0] araddr;  logic [7:0] arlen;
  logic [2:0]  arsize;  logic [1:0] arburst;
  logic        arvalid;
  logic        arready;      // = ~r_vld：上一笔 R 未取完不接受新 AR（否则 r_tot 被覆盖）
  logic        m_tvalid, m_tready = 1'b1;
  logic [255:0] m_tdata;  logic [31:0] m_tkeep;  logic m_tlast;

  dm256_shim u_dm (
    .clk(clk), .rstn(rstn),
    .cmd_tvalid(cmd_tvalid), .cmd_tready(cmd_tready), .cmd_tdata(cmd_tdata),
    .araddr(araddr), .arlen(arlen), .arsize(arsize), .arburst(arburst),
    .arvalid(arvalid), .arready(arready),
    .m_tvalid(m_tvalid), .m_tdata(m_tdata), .m_tkeep(m_tkeep), .m_tlast(m_tlast),
    .m_tready(m_tready));

  // ---- AXI 从机（只实现读通道）----
  logic clr_meas = 1'b0;   // 统一清零脉冲（避免 initial 与 always_ff 双重驱动）
  task automatic reset_meas(); clr_meas = 1'b1; @(posedge clk); clr_meas = 1'b0; endtask
  localparam int MAX_AR = 80;
  int          ar_rec_n;
  logic [31:0] ar_rec_addr [0:MAX_AR-1];
  logic [7:0]  ar_rec_len  [0:MAX_AR-1];
  logic [2:0]  ar_rec_size [0:MAX_AR-1];
  logic [1:0]  ar_rec_burst[0:MAX_AR-1];
  logic [8:0]  r_idx, r_tot;
  logic        r_vld;

  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      r_vld <= 1'b0; r_idx <= 9'd0; r_tot <= 9'd0; ar_rec_n <= 0;
    end else if (clr_meas) begin ar_rec_n <= 0;
    end else begin
      if (arvalid && arready) begin
        ar_rec_n              <= ar_rec_n + 1;
        ar_rec_addr[ar_rec_n] <= araddr;
        ar_rec_len[ar_rec_n]  <= arlen;
        ar_rec_size[ar_rec_n] <= arsize;
        ar_rec_burst[ar_rec_n]<= arburst;
        $display("  [ar] #%0d addr=%h len=%0d size=%0d burst=%b", ar_rec_n, araddr, arlen, arsize, arburst);
        r_tot                 <= {1'b0, arlen} + 9'd1;
        r_idx                 <= 9'd0;
        r_vld                 <= 1'b1;
      end else if (r_vld) begin
        if ((r_idx + 9'd1) >= r_tot) r_vld <= 1'b0;
        else                         r_idx  <= r_idx + 9'd1;
      end
    end
  end
  assign arready = ~r_vld;
  assign rvalid = r_vld;
  assign rlast  = r_vld && ((r_idx + 9'd1) >= r_tot);
  logic [255:0] rdata;  assign rdata = 256'd0;
  logic [1:0]   rresp;  assign rresp = 2'b00;

  // ---- 流侧观测 ----
  int stream_beats, stream_last_cnt;
  always_ff @(posedge clk or negedge rstn) begin
    if (!rstn) begin
      stream_beats <= 0; stream_last_cnt <= 0;
    end else if (clr_meas) begin stream_beats <= 0; stream_last_cnt <= 0;
    end else if (m_tvalid && m_tready) begin
      stream_beats <= stream_beats + 1;
      if (stream_beats < 4) $display("  [t] beat=%0d last=%b tkeep=%h", stream_beats, m_tlast, m_tkeep);
      if (m_tlast) stream_last_cnt <= stream_last_cnt + 1;
    end
  end

  // ---- AR 持续期 / R 通道监视（诊断）----
  int arv_n = 0;
  always @(posedge clk) begin
    if (arvalid && arv_n < 6) begin
      arv_n <= arv_n + 1;
      $display("  [arv] v=%b r=%b len=%0d size=%0d burst=%b", arvalid, arready, arlen, arsize, arburst);
    end
  end
  int r_n = 0;
  always @(posedge clk) begin
    if (r_vld && r_n < 6) begin
      r_n <= r_n + 1;
      $display("  [r] idx=%0d tot=%0d last=%b", r_idx, r_tot, rlast);
    end
  end

// ---- 命令通道监视（诊断）----
  int cmd_mon_n = 0;
  always @(posedge clk) begin
    if (cmd_tvalid && cmd_mon_n < 12) begin
      cmd_mon_n <= cmd_mon_n + 1;
      $display("  [cmd] tv=%b tr=%b btt=%h addr=%h eof=%b @%0t",
        cmd_tvalid, cmd_tready, cmd_tdata[15:0], cmd_tdata[63:32], cmd_tdata[30], $time);
    end
  end

// ---- 检查框架 ----
  int pass_n = 0, fail_n = 0;
  task automatic chk(input string name, input logic cond, input string detail);
    if (cond) begin
      pass_n = pass_n + 1;
      $display("  [PASS] %-30s %s", name, detail);
    end else begin
      fail_n = fail_n + 1;
      $display("  [FAIL] %-30s %s", name, detail);
    end
  endtask

  task automatic do_cmd(input logic [31:0] addr, input logic [15:0] btt,
                        input logic [3:0] tag, input logic eof, input logic noise);
    cmd_tdata  = mk_cmd(addr, btt, tag, eof, noise);
    cmd_tvalid = 1'b1;
    begin : wait_rdy
      int n; n = 0;
      // AXIS 握手：tvalid 与 tready 同拍为 1 才成交；成交后**立刻**撤 tvalid，
      // 否则保持 2 拍会被 DataMover 当成两条命令（实测 n=2 就是这么来的）。
      @(posedge clk);
      while (cmd_tready !== 1'b1 && n < 400) begin @(posedge clk); n = n + 1; end
      if (cmd_tready !== 1'b1)
        $display("  [diag] cmd_tready 未拉高：tready=%b n=%0d @%0t", cmd_tready, n, $time);
    end
    // ★必须用非阻塞：阻塞赋值会在同一沿的 active 区就把 tvalid 拉低，
    //   DUT 的 always_ff 可能采样到 0 ⇒ 命令丢失（实测 n=0 就是这么来的）。
    cmd_tvalid <= 1'b0;
  endtask

  task automatic wait_stream(input int max_cycles);
    int n; n = 0;
    while ((stream_last_cnt == 0) && (n < max_cycles)) begin @(posedge clk); n = n + 1; end
    repeat (20) @(posedge clk);
  endtask

  // =============================================================================
  initial begin
    int exp_beats, i;
    logic [8:0] acc_beats;
    logic all_le_63;

    cmd_tvalid = 1'b0; cmd_tdata = 72'd0;

    $display("============================================================");
    $display(" tb_dm_cmd : DataMover 72bit 命令字位域实证校验");
    $display("============================================================");

    repeat (5) @(posedge clk);
    rstn = 1'b1;
    repeat (20) @(posedge clk);
    $display("  [diag] 复位已释放：cmd_tready=%b arready=%b", cmd_tready, arready);

    // ---------------- T1 / T2 / T5 ----------------
    $display("\n-- T1/T2/T5 : addr=0x0100_0000 btt=32 eof=1 --");
    reset_meas();
    do_cmd(32'h0100_0000, 16'd32, 4'h0, 1'b1, 1'b0);
    wait_stream(3000);
    exp_beats = (32 + 31) / 32;
    chk("T1 ARADDR == SADDR", (ar_rec_n>=1) && (ar_rec_addr[0]==32'h0100_0000),
        $sformatf("n=%0d addr0=%h", ar_rec_n, (ar_rec_n>=1)?ar_rec_addr[0]:32'hxxxx));
    chk("T2 beat 数 == ceil(btt/32)", stream_beats == exp_beats,
        $sformatf("beats=%0d exp=%0d", stream_beats, exp_beats));
    chk("T5 tlast 恰好 1 次", stream_last_cnt == 1, $sformatf("cnt=%0d", stream_last_cnt));

    // ---------------- T3 噪声位 ----------------
    $display("\n-- T3 : 命令字 bit20 放噪声，必须被忽略 --");
    reset_meas();
    do_cmd(32'h0100_1000, 16'd32, 4'h0, 1'b1, 1'b1);
    wait_stream(3000);
    chk("T3 噪声不改变传输量", stream_beats == exp_beats,
        $sformatf("beats=%0d exp=%0d", stream_beats, exp_beats));
    chk("T3 噪声不改变地址", (ar_rec_n>=1) && (ar_rec_addr[0]==32'h0100_1000),
        $sformatf("addr0=%h", (ar_rec_n>=1)?ar_rec_addr[0]:32'hxxxx));

    // ---------------- T2 多拍 ----------------
    $display("\n-- T2 : addr=0x0100_2000 btt=4096 (128 拍) --");
    reset_meas();
    do_cmd(32'h0100_2000, 16'd4096, 4'h0, 1'b1, 1'b0);
    wait_stream(6000);
    exp_beats = (4096 + 31) / 32;
    chk("T2 4096B → 128 拍", stream_beats == exp_beats,
        $sformatf("beats=%0d exp=%0d", stream_beats, exp_beats));
    chk("T2 ARLEN == 127", (ar_rec_n>=1) && (ar_rec_len[0]==8'd127),
        $sformatf("arlen0=%0d", (ar_rec_n>=1)?ar_rec_len[0]:8'hxx));
    chk("T2 ARSIZE == 32B(101)", (ar_rec_n>=1) && (ar_rec_size[0]==3'b101), $sformatf("size0=%b", (ar_rec_n>=1)?ar_rec_size[0]:3'bxxx));
    chk("T2 ARBURST == INCR(01)", (ar_rec_n>=1) && (ar_rec_burst[0]==2'b01), $sformatf("burst0=%b", (ar_rec_n>=1)?ar_rec_burst[0]:2'bxx));

    // ---------------- T4 burst 拆分 ----------------
    $display("\n-- T4 : addr=0x0200_0000 btt=65504 (2047 拍, burst 上限 64) --");
    reset_meas();
    do_cmd(32'h0200_0000, 16'd65504, 4'h0, 1'b1, 1'b0);
    wait_stream(40000);
    exp_beats = (65504 + 31) / 32;
    chk("T4 65504B → 2047 拍", stream_beats == exp_beats,
        $sformatf("beats=%0d exp=%0d", stream_beats, exp_beats));
    acc_beats = 0; all_le_63 = 1'b1;
    for (i = 0; i < ar_rec_n && i < MAX_AR; i = i + 1) begin
      if (ar_rec_len[i] > 8'd63) all_le_63 = 1'b0;
      acc_beats = acc_beats + {1'b0, ar_rec_len[i]} + 9'd1;
    end
    chk("T4 每笔 ARLEN <= 63", all_le_63, $sformatf("AR 笔数=%0d", ar_rec_n));
    chk("T4 AR 拍数合计 == 2047", acc_beats == 9'd2047, $sformatf("sum=%0d", acc_beats));
    chk("T4 拆成多笔 AR", ar_rec_n > 1, $sformatf("AR 笔数=%0d", ar_rec_n));

    // ---------------- T6 TAG ----------------
    $display("\n-- T6 : TAG=0xA 不影响地址/长度 --");
    reset_meas();
    do_cmd(32'h0300_0000, 16'd256, 4'hA, 1'b1, 1'b0);
    wait_stream(3000);
    chk("T6 地址不变", (ar_rec_n>=1) && (ar_rec_addr[0]==32'h0300_0000),
        $sformatf("addr0=%h", (ar_rec_n>=1)?ar_rec_addr[0]:32'hxxxx));
    chk("T6 长度不变", stream_beats == 8, $sformatf("beats=%0d exp=8", stream_beats));

    $display("\n============================================================");
    $display(" tb_dm_cmd SUMMARY pass=%0d fail=%0d", pass_n, fail_n);
    if (fail_n == 0) $display(" DM_CMD_LAYOUT_OK");
    else             $display(" DM_CMD_LAYOUT_MISMATCH <= 位域猜错，必须修正");
    $display("============================================================");
    if (fail_n != 0) $fatal(1, "命令字位域校验失败");
    $finish;
  end

  initial begin
    #3_000_000;
    $display("[tb_dm_cmd] TIMEOUT");
    $fatal(1, "超时");
  end

endmodule
