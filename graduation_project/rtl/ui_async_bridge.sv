// ============================================================================
// ui_async_bridge —— 100 MHz(IP) 与 300 MHz(MIG ui_clk) 之间的 native UI 异步桥
//
//   为什么需要它（实测数据，勿删）：
//     MIG DDR4-2400 + nCK_PER_CLK=4 ⇒ ui_clk = 300 MHz（tCK 833 ps / 4）
//     而 IP 全速在 pl_clk0 = 99.999 MHz。
//     native UI 的 app_* 全部同步于 ui_clk：100 MHz 发出的 1 拍 app_en（10 ns）
//     在 300 MHz 侧会被看到 3 个沿 ⇒ 同一条命令被登记 3 次。
//     所以 **必须跨域**，本模块提供 4 条异步通道。
//
//   通道划分（每条都是 gray 码双时钟 FIFO）：
//     cmd_fifo   100→300 : {kind(1), addr(64), beats(8)}
//     wdata_fifo 100→300 : {data(256), strb(32), last(1)}
//     rdata_fifo 300→100 : {data(256), last(1)}
//     commit_fifo 300→100: 1 bit（posted 写完成令牌）
//
//   握手语义（与 mux 的 ui_* 端口一致）：
//     rd_ack / wr_ack : 命令 FIFO 有余量 ⇒ 收下请求（同域组合，无 CDC）
//     wr_ready        : 写数据 FIFO 有余量 ⇒ 可送一拍（同域组合）
//     wr_commit       : 每弹出一个令牌给 1 拍脉冲
//
//   内含 mig_ui_master（在 ui_clk 域），这样顶层只换一个例化。
// ============================================================================
`timescale 1ns/1ps

// ---------------------------------------------------------------- 异步 FIFO
module ui_afifo #(
  parameter int W  = 8,
  parameter int AW = 3            // 深度 = 2**AW
) (
  input  logic          wclk,
  input  logic          wrst_n,
  input  logic          winc,
  input  logic [W-1:0]  wdata,
  output logic          wfull,
  input  logic          rclk,
  input  logic          rrst_n,
  input  logic          rinc,
  output logic [W-1:0]  rdata,
  output logic          rempty
);
  localparam int D = 1 << AW;

  logic [W-1:0] mem [0:D-1];
  logic [AW:0]  wbin, wgray, rbin, rgray;
  // ★ASYNC_REG：这两对是跨时钟域的**双触发器同步器**，必须：
  //   (1) 不被综合优化成单触发器（否则亚稳态概率上升）
  //   (2) 布局时被 placer 放进同一个 slice 的相邻 FF（缩短 MTBF 关键路径）
  //   缺失此属性时 Vivado 会把它们当普通逻辑，跨域采样点可能被拆到不同 slice。
  //   （时序本身由 efhi_axu15eg.xdc 的 set_clock_groups -asynchronous 排除，
  //     但 ASYNC_REG 保证的是物理实现质量，两者缺一不可。）
  (* ASYNC_REG = "TRUE" *) logic [AW:0] wgray_s1, wgray_s2;
  (* ASYNC_REG = "TRUE" *) logic [AW:0] rgray_s1, rgray_s2;

  // ---- 写侧
  wire [AW:0] wbin_nxt  = wbin + (winc && !wfull);
  wire [AW:0] wgray_nxt = (wbin_nxt >> 1) ^ wbin_nxt;
  always_ff @(posedge wclk or negedge wrst_n) begin
    if (!wrst_n) begin
      wbin  <= '0;
      wgray <= '0;
    end else begin
      wbin  <= wbin_nxt;
      wgray <= wgray_nxt;
      if (winc && !wfull) mem[wbin[AW-1:0]] <= wdata;
    end
  end
  // 读指针同步到写域
  always_ff @(posedge wclk or negedge wrst_n) begin
    if (!wrst_n) {rgray_s2, rgray_s1} <= '0;
    else         {rgray_s2, rgray_s1} <= {rgray_s1, rgray};
  end
  // ★必须用**当前** wgray 判满：用 wgray_nxt 会与 wbin_nxt（依赖 !wfull）形成组合环
  assign wfull = (wgray == {~rgray_s2[AW:AW-1], rgray_s2[AW-2:0]});

  // ---- 读侧
  wire [AW:0] rbin_nxt  = rbin + (rinc && !rempty);
  wire [AW:0] rgray_nxt = (rbin_nxt >> 1) ^ rbin_nxt;
  always_ff @(posedge rclk or negedge rrst_n) begin
    if (!rrst_n) begin
      rbin  <= '0;
      rgray <= '0;
    end else begin
      rbin  <= rbin_nxt;
      rgray <= rgray_nxt;
    end
  end
  always_ff @(posedge rclk or negedge rrst_n) begin
    if (!rrst_n) {wgray_s2, wgray_s1} <= '0;
    else         {wgray_s2, wgray_s1} <= {wgray_s1, wgray};
  end
  assign rempty = (rgray == wgray_s2);
  assign rdata  = mem[rbin[AW-1:0]];

endmodule

// ---------------------------------------------------------------- 异步桥本体
module ui_async_bridge #(
  parameter int ADDR_W = 64,
  parameter int DATA_W = 256,      // 32 B 拍 = 1 个 UI 字
  parameter int UI_AW  = 29
) (
  // ---------------- 100 MHz 侧（与 axi_master_mux_multi 的 ui_* 对接）
  input  logic                      clk,            // 100 MHz
  input  logic                      reset_n,
  input  logic                      rd_req,
  input  logic [ADDR_W-1:0]         rd_addr,
  //  ★§159 第 1 步：读拍数 8 -> 20（与 mig_ui_master.BEATS_W 一致）
  //    cmd_fifo 的 beats 字段随之从 8 位扩到 20 位（读写共用同一字段，
  //    写侧只用低 8 位、高位补零）。FIFO 宽度 1+ADDR_W+8 -> 1+ADDR_W+20。
  input  logic [19:0]               rd_beats,
  output logic                      rd_ack,
  output logic                      rd_valid,
  output logic [DATA_W-1:0]         rd_data,
  output logic                      rd_last,
  input  logic                      rd_ready,
  input  logic                      wr_req,
  input  logic [ADDR_W-1:0]         wr_addr,
  input  logic [7:0]                wr_beats,
  output logic                      wr_ack,
  input  logic                      wr_valid,
  input  logic [DATA_W-1:0]         wr_data,
  input  logic [DATA_W/8-1:0]       wr_strb,
  input  logic                      wr_last,
  output logic                      wr_ready,
  output logic                      wr_commit,

  // ---------------- 300 MHz 侧（MIG ui_clk 域）
  input  logic                      clk_ui,
  input  logic                      reset_ui_n,
  input  logic                      init_calib_complete,
  output logic [UI_AW-1:0]          app_addr,
  output logic [2:0]                app_cmd,
  output logic                      app_en,
  input  logic                      app_rdy,
  output logic [DATA_W-1:0]         app_wdf_data,
  output logic                      app_wdf_wren,
  output logic                      app_wdf_end,
  output logic [DATA_W/8-1:0]       app_wdf_mask,
  input  logic                      app_wdf_rdy,
  input  logic [DATA_W-1:0]         app_rd_data,
  input  logic                      app_rd_data_valid,
  input  logic                      app_rd_data_end
);

  // ================================================================ FIFO 实例
  // cmd：{kind, addr, beats}   kind 1=读 0=写
  localparam int CW = 1 + ADDR_W + 20;   // ★§159：beats 字段 8 -> 20
  logic          cmd_winc, cmd_wfull, cmd_rinc, cmd_rempty;
  logic [CW-1:0] cmd_wdata, cmd_rdata;

  // 写数据：{data, strb, last}
  localparam int WW = DATA_W + DATA_W/8 + 1;
  logic          wd_winc, wd_wfull, wd_rinc, wd_rempty;
  logic [WW-1:0] wd_wdata, wd_rdata;

  // 读数据：{data, last}
  localparam int RW = DATA_W + 1;
  logic          rd_winc, rd_wfull, rd_rinc, rd_rempty;
  logic [RW-1:0] rd_wdata, rd_rdata;

  // 完成令牌：1 bit
  logic          cm_winc, cm_wfull, cm_rinc, cm_rempty;
  logic [0:0]    cm_wdata, cm_rdata;

  ui_afifo #(.W(CW), .AW(3)) u_cmd (
    .wclk(clk), .wrst_n(reset_n), .winc(cmd_winc), .wdata(cmd_wdata), .wfull(cmd_wfull),
    .rclk(clk_ui), .rrst_n(reset_ui_n), .rinc(cmd_rinc), .rdata(cmd_rdata), .rempty(cmd_rempty));

  ui_afifo #(.W(WW), .AW(3)) u_wdata (
    .wclk(clk), .wrst_n(reset_n), .winc(wd_winc), .wdata(wd_wdata), .wfull(wd_wfull),
    .rclk(clk_ui), .rrst_n(reset_ui_n), .rinc(wd_rinc), .rdata(wd_rdata), .rempty(wd_rempty));

  ui_afifo #(.W(RW), .AW(5)) u_rdata (
    .wclk(clk_ui), .wrst_n(reset_ui_n), .winc(rd_winc), .wdata(rd_wdata), .wfull(rd_wfull),
    .rclk(clk), .rrst_n(reset_n), .rinc(rd_rinc), .rdata(rd_rdata), .rempty(rd_rempty));

  ui_afifo #(.W(1), .AW(3)) u_cmt (
    .wclk(clk_ui), .wrst_n(reset_ui_n), .winc(cm_winc), .wdata(cm_wdata), .wfull(cm_wfull),
    .rclk(clk), .rrst_n(reset_n), .rinc(cm_rinc), .rdata(cm_rdata), .rempty(cm_rempty));

  // ================================================================ 100 MHz 侧
  // 请求是**电平**（主方保持到 ack），必须只在"新请求"那一拍入队一次，
  // 否则请求保持期间会重复入队（每拍一条命令）。
  logic rd_req_q, wr_req_q, rd_ack_r, wr_ack_r;
  // ★"本次请求是否已入队"标志（替代"上一拍 req 是否高"）：
  //   原实现 `rd_new = rd_req && !rd_req_q && !cmd_wfull` 有致命缺陷——
  //   若 req 拉高的那一拍恰好 cmd_wfull=1，则 rd_new 仍为 0（不入队），
  //   但 rd_req_q 照样被置 1 ⇒ 此后 !rd_req_q 恒 0 ⇒ **该笔读命令永久丢失**，
  //   rd_ack 也永不来 ⇒ 主方等数据、桥不给 ⇒ rd_active 永挂（实测 SCAN 128 拍读丢失、
  //   quant_busy 永 1、T_SCANQUANT 卡死、ERROR_CODE=3）。真 MIG 的 cmd FIFO 也会满，
  //   故这是可上板的真实缺陷，不只在仿真。
  //   改为：只要 req 保持且 FIFO 有空就入队一次，入队成功后才置 isr。
  logic rd_isr, wr_isr;
  wire  rd_new = rd_req && !rd_isr && !cmd_wfull;
  wire  wr_new = wr_req && !wr_isr && !rd_req && !cmd_wfull;

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rd_req_q <= 1'b0; wr_req_q <= 1'b0;
      rd_ack_r <= 1'b0; wr_ack_r <= 1'b0;
      rd_isr   <= 1'b0; wr_isr   <= 1'b0;
    end else begin
      rd_req_q <= rd_req;                 // 仅保留作调试观测
      wr_req_q <= wr_req;
      if (!rd_req)     rd_isr <= 1'b0;    // 请求撤销 ⇒ 重新武装
      else if (rd_new) rd_isr <= 1'b1;    // 已入队 ⇒ 本笔不再重复入队
      if (!wr_req)     wr_isr <= 1'b0;
      else if (wr_new) wr_isr <= 1'b1;
      if (rd_new)      rd_ack_r <= 1'b1;
      else if (!rd_req) rd_ack_r <= 1'b0;
      if (wr_new)      wr_ack_r <= 1'b1;
      else if (!wr_req) wr_ack_r <= 1'b0;
    end
  end
  assign rd_ack = rd_ack_r;
  assign wr_ack = wr_ack_r;

  // 读/写命令入队（同一 cmd FIFO，kind 区分）
  assign cmd_winc  = rd_new || wr_new;
  //  ★§159：beats 字段 20 位。读侧用全部 20 位；写侧只用低 8 位（单笔写 ≤ 256 拍），高位补零。
  assign cmd_wdata = rd_new ? {1'b1, rd_addr, rd_beats}
                            : {1'b0, wr_addr, 12'd0, wr_beats};

  // 写数据入队
  assign wr_ready = !wd_wfull;
  assign wd_winc  = wr_valid && wr_ready;
  assign wd_wdata = {wr_data, wr_strb, wr_last};

  // 读数据出队（head 直连，rd_ready 弹）
  assign rd_valid = !rd_rempty;
  //  packed 为 {data(DATA_W), last(1)} ⇒ data 在 [DATA_W:1]，last 在 [0]
  assign rd_data  = rd_rdata[DATA_W:1];
  assign rd_last  = rd_rdata[0];
  assign rd_rinc  = rd_ready && !rd_rempty;

  // 完成令牌：有就弹（每令牌给 1 拍脉冲）
  assign wr_commit = !cm_rempty;
  assign cm_rinc   = !cm_rempty;

  // ================================================================ 300 MHz 侧
  logic        eng_rd_req, eng_rd_ack, eng_rd_valid, eng_rd_last, eng_rd_ready;
  logic [ADDR_W-1:0] eng_rd_addr, eng_wr_addr;
  //  ★§159：读侧 20 位，写侧仍 8 位（单笔写 ≤ 256 拍，不需要扩）
  logic [19:0] eng_rd_beats;
  logic [7:0]  eng_wr_beats;
  logic [DATA_W-1:0] eng_rd_data, eng_wr_data;
  logic [DATA_W/8-1:0] eng_wr_strb;
  logic        eng_wr_req, eng_wr_ack, eng_wr_valid, eng_wr_ready, eng_wr_last, eng_wr_commit;

  // 命令出队：读命令给 rd_req，写命令给 wr_req；被受理后弹出
  wire cmd_is_rd = cmd_rdata[CW-1];
  //  ★§159：beats 字段 20 位 ⇒ 切片基准从 8 改为 20
  wire [ADDR_W-1:0] cmd_addr  = cmd_rdata[CW-2 : 20];
  wire [19:0]       cmd_beats = cmd_rdata[19:0];

  assign eng_rd_req   = !cmd_rempty && cmd_is_rd;
  assign eng_rd_addr  = cmd_addr;
  assign eng_rd_beats = cmd_beats;
  assign eng_wr_req   = !cmd_rempty && !cmd_is_rd;
  assign eng_wr_addr  = cmd_addr;
  assign eng_wr_beats = cmd_beats;

  assign cmd_rinc = (eng_rd_req && eng_rd_ack) || (eng_wr_req && eng_wr_ack);

  // 写数据出队 → engine
  assign eng_wr_valid = !wd_rempty;
  assign eng_wr_data  = wd_rdata[WW-1 -: DATA_W];
  assign eng_wr_strb  = wd_rdata[DATA_W/8 : 1];
  assign eng_wr_last  = wd_rdata[0];
  assign wd_rinc      = eng_wr_valid && eng_wr_ready;

  // 读数据入队 ← engine
  assign rd_winc  = eng_rd_valid && !rd_wfull;
  assign rd_wdata = {eng_rd_data, eng_rd_last};
  assign eng_rd_ready = !rd_wfull;

  // 完成令牌入队 ← engine
  assign cm_winc  = eng_wr_commit;
  assign cm_wdata = 1'b1;

  mig_ui_master #(
    .ADDR_W (ADDR_W),
    .BEAT_B (DATA_W/8),
    .UI_DW  (DATA_W),
    .UI_AW  (UI_AW)
  ) u_eng (
    .clk(clk_ui), .reset_n(reset_ui_n),
    .rd_req(eng_rd_req), .rd_addr(eng_rd_addr), .rd_beats(eng_rd_beats),
    .rd_ack(eng_rd_ack), .rd_valid(eng_rd_valid), .rd_data(eng_rd_data),
    .rd_last(eng_rd_last), .rd_ready(eng_rd_ready),
    .wr_req(eng_wr_req), .wr_addr(eng_wr_addr), .wr_beats(eng_wr_beats),
    .wr_ack(eng_wr_ack), .wr_valid(eng_wr_valid), .wr_data(eng_wr_data),
    .wr_strb(eng_wr_strb), .wr_last(eng_wr_last), .wr_ready(eng_wr_ready),
    .wr_commit(eng_wr_commit),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid),
    .init_calib_complete(init_calib_complete)
  );

endmodule
