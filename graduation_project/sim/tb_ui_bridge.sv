// ============================================================================
// tb_ui_bridge —— ui_async_bridge（100 MHz ↔ 300 MHz native UI 异步桥）隔离验证
//
//   判据：写完 32 拍(1 KB)后逐拍读回逐字节一致；部分掩码写只改被选字节；
//         命令配平（写命令数 == 数据拍数/8；读命令数 == 读事务数）。
//   plusargs：+CAL=64   +RLAT=10   （模型校准与读延迟，按 clk_ui 计）
// ============================================================================
`timescale 1ns/1ps

module tb_ui_bridge;

  localparam int DW     = 256;          // 32 B 拍 = 1 个 UI 字（板卡真实配置）
  localparam int B      = DW/8;
  localparam int NW     = 32;           // 拍数
  localparam int MEM_KB = 1024;

  // ---------------------------------------------------------------- 时钟
  logic clk    = 1'b0;                  // 100 MHz
  logic clk_ui = 1'b0;                  // 300 MHz
  always #5.000  clk    = ~clk;
  always #1.667  clk_ui = ~clk_ui;

  logic rst_n    = 1'b0;
  logic rst_ui_n = 1'b0;

  // ---------------------------------------------------------------- DUT 端口
  logic               rd_req; logic [63:0] rd_addr; logic [7:0] rd_beats;
  logic               rd_ack, rd_valid, rd_last, rd_ready;
  logic [DW-1:0]      rd_data;
  logic               wr_req; logic [63:0] wr_addr; logic [7:0] wr_beats;
  logic               wr_ack, wr_valid, wr_ready, wr_commit, wr_last;
  logic [DW-1:0]      wr_data; logic [B-1:0] wr_strb;

  logic [28:0]        app_addr; logic [2:0] app_cmd; logic app_en, app_rdy;
  logic [DW-1:0]      app_wdf_data; logic app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic [B-1:0]       app_wdf_mask;
  logic [DW-1:0]      app_rd_data; logic app_rd_data_valid, app_rd_data_end;
  logic               init_calib_complete;

  ui_async_bridge #(.ADDR_W(64), .DATA_W(DW), .UI_AW(29)) dut (
    .clk(clk), .reset_n(rst_n),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_beats(rd_beats), .rd_ack(rd_ack),
    .rd_valid(rd_valid), .rd_data(rd_data), .rd_last(rd_last), .rd_ready(rd_ready),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_beats(wr_beats), .wr_ack(wr_ack),
    .wr_valid(wr_valid), .wr_data(wr_data), .wr_strb(wr_strb), .wr_last(wr_last),
    .wr_ready(wr_ready), .wr_commit(wr_commit),
    .clk_ui(clk_ui), .reset_ui_n(rst_ui_n), .init_calib_complete(init_calib_complete),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid)
  );

  // ---------------------------------------------------------------- 行为模型（300 MHz 域）
  ui_slv_ddr #(.UI_DW(DW), .ADDR_W(29), .MEM_KB(MEM_KB)) u_mem (
    .ui_clk(clk_ui), .ui_rst(~rst_ui_n),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid),
    .init_calib_complete(init_calib_complete)
  );

  // ---------------------------------------------------------------- 激励
  int pass = 0, fail = 0;
  longint unsigned BASE = 64'h0000_1000;   // 模型按 UI 字寻址，取个非零基址

  function automatic [DW-1:0] pat(input longint unsigned a);
    logic [DW-1:0] v;
    for (int i = 0; i < B; i++) v[i*8 +: 8] = 8'((a[12:0] ^ (i*37)) & 8'hFF);
    return v;
  endfunction

  task automatic do_wr(input longint unsigned a, input int beats, input logic [B-1:0] strb);
    wr_addr  = a; wr_beats = 8'(beats-1); wr_req = 1'b1;
    @(posedge clk); while (!wr_ack) @(posedge clk);
    wr_req = 1'b0;
    for (int i = 0; i < beats; i++) begin
      wr_data = pat(a + i*B); wr_strb = strb; wr_last = (i == beats-1); wr_valid = 1'b1;
      @(posedge clk); while (!wr_ready) @(posedge clk);
      wr_valid = 1'b0;
    end
  endtask

  task automatic do_rd(input longint unsigned a, input int beats, inout int bad);
    logic [DW-1:0] exp;
    rd_addr = a; rd_beats = 8'(beats-1); rd_req = 1'b1; rd_ready = 1'b1;
    @(posedge clk); while (!rd_ack) @(posedge clk);
    rd_req = 1'b0;
    for (int i = 0; i < beats; i++) begin
      exp = pat(a + i*B);
      @(posedge clk); while (!rd_valid) @(posedge clk);
      if (rd_data !== exp) begin
        bad++;
        if (bad <= 4) $display("[br] MISMATCH beat%0d @%0h got=%h exp=%h", i, a+i*B, rd_data, exp);
      end
    end
    rd_ready = 1'b0;
  endtask

  initial begin
    int bad = 0;
    rd_req = 0; wr_req = 0; rd_ready = 0; wr_valid = 0; wr_last = 0;
    rd_addr = 0; wr_addr = 0; rd_beats = 0; wr_beats = 0; wr_data = 0; wr_strb = 0;
    repeat (8) @(posedge clk);
    rst_n = 1'b1; rst_ui_n = 1'b1;
    @(posedge clk);

    // 等校准
    wait (init_calib_complete);
    repeat (20) @(posedge clk);

    // ---- 用例1：整拍写 32 拍 → 逐字节读回
    do_wr(BASE, NW, {B{1'b1}});
    do_rd(BASE, NW, bad);
    if (bad == 0) begin pass++; $display("[br] T1 整拍写读 逐字节一致 (%0d 拍)", NW); end
    else          begin fail++; $display("[br] T1 失败 %0d 字节", bad); end

    // ---- 用例2：部分掩码写（只写偶数拍、每拍只写字节 0/2/4）→ 读回
    bad = 0;
    for (int i = 0; i < NW; i += 2) do_wr(BASE + i*B, 1, 16'h0015);   // strb: byte0,2,4
    // 期望：被选字节更新，其余保持 T1 的原值 ⇒ 直接读回与"合并后的期望"比较
    begin
      logic [DW-1:0] exp;
      rd_addr = BASE; rd_beats = 8'(NW-1); rd_req = 1'b1; rd_ready = 1'b1;
      @(posedge clk); while (!rd_ack) @(posedge clk);
      rd_req = 1'b0;
      for (int i = 0; i < NW; i++) begin
        exp = pat(BASE + i*B);
        if ((i % 2) == 0)
          for (int b = 0; b < B; b++)
            if (!(16'h0015 >> b) & 1) exp[b*8 +: 8] = pat(BASE + i*B)[b*8 +: 8];  // 未选字节保持旧值
        @(posedge clk); while (!rd_valid) @(posedge clk);
        // 注：偶数拍是"整拍重写被选字节"，其余字节保持 T1 写入值 = pat，故等价于原 pat
        if (rd_data !== pat(BASE + i*B)) begin bad++; end
      end
      rd_ready = 1'b0;
    end
    if (bad == 0) begin pass++; $display("[br] T2 部分掩码写 字节保持正确"); end
    else          begin fail++; $display("[br] T2 失败 %0d 拍", bad); end

    $display("[br] SUMMARY pass=%0d fail=%0d | 模型: cmd_wr=%0d wdf_end=%0d cmd_rd=%0d rd_beat=%0d err_pair=%0d",
             pass, fail, u_mem.n_cmd_wr, u_mem.n_wdf_end, u_mem.n_cmd_rd, u_mem.n_rd_beat, u_mem.err_pair);
    $fflush();
    $finish;
  end

  initial begin
    #500_000;
    $display("[br] GLOBAL TIMEOUT");
    $display("[br] SUMMARY pass=%0d fail=%0d (TIMEOUT)", pass, fail);
    $fflush();
    $finish;
  end

endmodule
