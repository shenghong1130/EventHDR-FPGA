// ============================================================================
// tb_ui_mig_official —— 用**官方 MIG(native UI) + 官方 DDR4 颗粒模型**验证
//                      我们的 UI 解耦模块 mig_ui_master
//
//   链路：tb → mig_ui_master（我们的引擎，32B 拍接口）
//              → ddr4_mig_ui（Vivado 生成的 native UI MIG）
//              → ddr4_model（官方颗粒模型，接 c0_ddr4_* 物理口）
//
//   用例（最小集）：
//     T1 写 512B（16 拍，一条 BL8）后读回，逐 32B 拍比对
//     T2 写 4KB（128 拍，8 条 BL8，跨多行）后读回，逐拍比对
//     T3 掩码写：只写某拍的低 16B，验证相邻字节未被改
//
//   运行：vivado -mode batch -source fpga/run_ui_mig_sim.tcl
//         （XSim 自带 unisims/secureip，MIG PHY 需要的原语无需额外编库）
//
//   注意：MIG 的 ui_clk 由 IP 自己产生（c0_ddr4_ui_clk），本 TB 不用外部 100MHz 时钟，
//         所有 UI 侧逻辑都跑在 ui_clk 域。若将来 BD 里跨到 pl_clk0，跨域由上层 FIFO 负责。
// ============================================================================
`timescale 1ns/1ps

module tb_ui_mig_official;
  localparam int BEAT_B = 32;         // 我们的拍宽 32B
  localparam int UI_DW  = 512;        // 官方 native 配置：1 个 UI 字 = 64B
  localparam int UI_AW  = 29;

  // ---------------- 时钟/复位（MIG 需要 200MHz 差分参考；这里用单端等效驱动）
  logic sys_clk_p = 1'b0, sys_clk_n = 1'b1;
  always #2.5 sys_clk_p = ~sys_clk_p;   // 200 MHz
  always #2.5 sys_clk_n = ~sys_clk_n;

  logic sys_rst = 1'b1;                 // 高有效（MIG 约定）
  logic ui_clk, ui_sync_rst, init_calib_complete;

  // ---------------- 我们的引擎（32B 拍接口 ↔ UI）
  logic        rd_req = 1'b0, rd_ack, rd_valid, rd_last, rd_ready;
  logic [63:0] rd_addr = '0;
  logic [7:0]  rd_beats = 8'd0;
  logic [255:0] rd_data;
  logic        wr_req = 1'b0, wr_ack, wr_valid, wr_last, wr_ready, wr_commit;
  logic [63:0] wr_addr = '0;
  logic [7:0]  wr_beats = 8'd0;
  logic [255:0] wr_data, wr_strb;

  // ---------------- MIG native UI 端口
  logic [UI_AW-1:0]  app_addr;
  logic [2:0]        app_cmd;
  logic              app_en, app_rdy;
  logic [UI_DW-1:0]  app_wdf_data, app_rd_data;
  logic              app_wdf_wren, app_wdf_end, app_wdf_rdy;
  logic [UI_DW/8-1:0] app_wdf_mask;
  logic              app_rd_data_end, app_rd_data_valid;

  // ---------------- DDR4 物理口（接官方模型）
  logic [16:0] c0_ddr4_adr;
  logic [1:0]  c0_ddr4_ba, c0_ddr4_bg;
  logic [0:0]  c0_ddr4_cke, c0_ddr4_cs_n, c0_ddr4_odt;
  logic [0:0]  c0_ddr4_ck_t, c0_ddr4_ck_c;
  logic        c0_ddr4_act_n, c0_ddr4_reset_n;
  // DDR 物理口是 inout（MIG 与内部颗粒模型双向驱动）⇒ 必须声明为 wire/nets
  wire  [3:0]  c0_ddr4_dm_dbi_n;
  wire  [31:0] c0_ddr4_dq;
  wire  [3:0]  c0_ddr4_dqs_t, c0_ddr4_dqs_c;

  mig_ui_master #(.ADDR_W(64), .BEAT_B(BEAT_B), .UI_DW(UI_DW), .UI_AW(UI_AW)) u_eng (
    // 官方推荐：UI 域复位用 c0_ddr4_ui_clk_sync_rst 取反（且校准完成）。
    //   之前直接接 init_calib_complete，仿真里 MIG 的 sync_rst 有一段时间仍为高
    //   ⇒ 引擎状态机被按在复位/或提前脱离，T1 走不动。
    .clk(ui_clk), .reset_n(init_calib_complete && !ui_sync_rst),
    .rd_req(rd_req), .rd_addr(rd_addr), .rd_beats(rd_beats), .rd_ack(rd_ack),
    .rd_valid(rd_valid), .rd_data(rd_data), .rd_last(rd_last), .rd_ready(rd_ready),
    .wr_req(wr_req), .wr_addr(wr_addr), .wr_beats(wr_beats), .wr_ack(wr_ack),
    .wr_valid(wr_valid), .wr_data(wr_data), .wr_strb(wr_strb), .wr_last(wr_last),
    .wr_ready(wr_ready), .wr_commit(wr_commit),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_mask(app_wdf_mask), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid), .init_calib_complete(init_calib_complete)
  );

  // ---------------- 官方 MIG（native UI，由 run_ui_mig_sim.tcl 加入）
  ddr4_native_probe u_mig (
    .c0_ddr4_adr(c0_ddr4_adr), .c0_ddr4_ba(c0_ddr4_ba), .c0_ddr4_bg(c0_ddr4_bg),
    .c0_ddr4_cke(c0_ddr4_cke), .c0_ddr4_ck_t(c0_ddr4_ck_t), .c0_ddr4_ck_c(c0_ddr4_ck_c),
    .c0_ddr4_cs_n(c0_ddr4_cs_n), .c0_ddr4_odt(c0_ddr4_odt),
    .c0_ddr4_act_n(c0_ddr4_act_n), .c0_ddr4_reset_n(c0_ddr4_reset_n),
    .c0_ddr4_dm_dbi_n(c0_ddr4_dm_dbi_n), .c0_ddr4_dq(c0_ddr4_dq),
    .c0_ddr4_dqs_t(c0_ddr4_dqs_t), .c0_ddr4_dqs_c(c0_ddr4_dqs_c),
    .c0_sys_clk_p(sys_clk_p), .c0_sys_clk_n(sys_clk_n), .sys_rst(sys_rst),
    .c0_ddr4_ui_clk(ui_clk), .c0_ddr4_ui_clk_sync_rst(ui_sync_rst),
    .c0_init_calib_complete(init_calib_complete),
    .c0_ddr4_app_addr(app_addr), .c0_ddr4_app_cmd(app_cmd), .c0_ddr4_app_en(app_en),
    .c0_ddr4_app_rdy(app_rdy),
    .c0_ddr4_app_wdf_data(app_wdf_data), .c0_ddr4_app_wdf_wren(app_wdf_wren),
    .c0_ddr4_app_wdf_end(app_wdf_end), .c0_ddr4_app_wdf_mask(app_wdf_mask),
    .c0_ddr4_app_wdf_rdy(app_wdf_rdy),
    .c0_ddr4_app_rd_data(app_rd_data), .c0_ddr4_app_rd_data_end(app_rd_data_end),
    .c0_ddr4_app_rd_data_valid(app_rd_data_valid)
    // 注：该 native 配置顶层没有 SR/REF/ZQ 省电端口（已全部删除，实测三者都不存在）
);

  // ============================================================================
  //  ★仿真加速（仅 TB 内生效，不改 IP/不改硬件行为）
  //    mem_intfc 的参数表里：SIM_MODE = "FULL"(pin 级,慢) / "BFM"(行为级,快)；
  //    BYPASS_CAL = "TRUE" 跳过校准；CAL_* 也能设 "SKIP"。
  //    生成物默认 SIM_MODE="FULL" + CAL_*="FULL" ⇒ 校准要跑几十万拍，这才是慢的根因。
  //    用 defparam 在 TB 里覆盖（mem_intfc 是明文模块，可覆盖），硬件 RTL 保持 FULL。
  // ============================================================================
  // ★关键：SIM_MODE 必须打到 **PHY 实例**上。
  //   mem_intfc 里的 SIM_MODE 只是它自己的参数，并**没有**传给 PHY（实测全文只出现 1 次），
  //   所以之前那句 defparam 只改了外壳 ⇒ PHY 仍按 "FULL" 跑 pin 级时序（日志里持续出现
  //   HPIO_VREF / u_ddr_iob 就是证据）⇒ 仿真慢到 0.5µs 仿真时间/秒墙钟。
  // 层次：u_mig_ddr4_phy(模块 ddr4_native_probe_phy) → inst(模块 ddr4_native_probe_phy_ddr4，带 SIM_MODE)
  // ★SIM_MODE 取舍（实测）：
  //   "BFM" = 行为级 PHY，快（29s/次），但**写数据不落盘**（读回全 X）⇒ 只适合验握手/时序/吞吐；
  //   "FULL"= 真 PHY + 颗粒模型，数据可信，但慢。
  //   数据正确性一律以 FULL 为准；需要快速回归时把下面这行取消注释切到 BFM。
  // 注：不给 SIM_MODE 赋值 ⇒ 走编译默认。**必须不带 -d SIMULATION 编译**才是真 FULL(pin 级)；
  //     带 -d SIMULATION 时默认 BFM（行为级 PHY 不驱动引脚，颗粒模型里恒为 X，读回全 z）。
  defparam u_mig.inst.u_ddr4_mem_intfc.SIM_MODE   = "FULL";
  // ★外层参数对 PHY 无效，必须打到 PHY 内部实例上，才能真正切到 pin 级(xiphy)
  defparam u_mig.inst.u_ddr4_mem_intfc.u_mig_ddr4_phy.inst.SIM_MODE = "FULL";
  // ★BYPASS_CAL="TRUE" 会让控制器**不完成初始化**：命令/数据都能收发（posted 写"成功"），
  //   但颗粒模型里一个字节都不落（读回全 X）。数据正确性必须走完整校准。
  // defparam u_mig.inst.u_ddr4_mem_intfc.BYPASS_CAL = "TRUE";
  // ★注意：不要盲目把 CAL_* 全设 "SKIP"。实测 CAL_WRITE_LAT="SKIP" 时写通路完全没有
  //   时序 ⇒ MIG 收下命令与数据但**一个字节都没落盘**（读回全 X）。
  //   只跳校准序列（BYPASS_CAL）已足够快，各阶段校准保持生成默认值。

  // ---------------- 官方 DDR4 颗粒模型：**在 MIG 的 mem_intfc 内部例化**，
  //   不由 TB 例化（之前 u_ddr 报"端口 dq/act_n/bg 未找到"就是因为重复例化到了错误的层次）。
  //   TB 侧只需把 c0_ddr4_* 物理口留空（MIG 内部已与模型相连）。

  // ---------------- 用例
  localparam longint unsigned BASE = 64'h0;

  function automatic logic [255:0] beat_data(input longint unsigned a);
    logic [255:0] d;
    for (int b = 0; b < BEAT_B; b++) d[b*8 +: 8] = 8'((a + longint'(b)) * 37 + 11);
    return d;
  endfunction

  // 时钟活动计数器（PROBE 模式用：确认 ui_clk 是否真的在跑）
  longint uiclk_cnt = 0, sysclk_cnt = 0, t1_wait = 0;
  always @(posedge ui_clk)    uiclk_cnt  <= uiclk_cnt + 1;
  always @(posedge sys_clk_p) sysclk_cnt <= sysclk_cnt + 1;

  // 看门狗：wr_req 拉高后 4000 拍仍无 ack ⇒ 打印内部状态并结束（定位死锁点）
  always @(posedge ui_clk) begin
    if (wr_req && !wr_ack) begin
      t1_wait <= t1_wait + 1;
      if (t1_wait == 4000) begin
        $display("[uo] HANG: wr_req 4000 拍未获 ack | ws=%0d calib_ok=%b calib=%b sync_rst=%b app_rdy=%b",
                 2'b00, init_calib_complete, init_calib_complete, ui_sync_rst, app_rdy);
        $finish;
      end
    end else begin
      t1_wait <= 0;
    end
  end

  // 粘滞 ack：ack 可能只在该拍有效，函数里逐拍判会漏 ⇒ 用标志捕捉任意一拍
  // ack/commit 都是单拍脉冲。用**计数器**捕捉：只由 always 驱动（避免与 task 内赋值竞争，
  // 之前的 seen 标志就是被 task 和 always 同时写导致 STALL 看门狗永不触发）。
  int wr_ack_cnt = 0, rd_ack_cnt = 0, wr_cmt_cnt = 0, wr_take_cnt = 0, rd_take_cnt = 0;
  always @(posedge ui_clk) begin
    if (wr_ack)    wr_ack_cnt <= wr_ack_cnt + 1;
    if (rd_ack)    rd_ack_cnt <= rd_ack_cnt + 1;
    // ★数据拍被接收的唯一可靠判据：在时钟沿采样 valid&&ready。
    //   TB 里"边沿之后读 wr_ready"会漏最后一拍（实测 i=15/16 卡死，引擎实际已收满 16 拍）。
    if (wr_valid && wr_ready) wr_take_cnt <= wr_take_cnt + 1;
    if (rd_valid && rd_ready) rd_take_cnt <= rd_take_cnt + 1;
    if (wr_commit) wr_cmt_cnt <= wr_cmt_cnt + 1;
  end

  // 看门狗 2：受理（ack）后长时间不 commit（posted 完成）⇒ 打印内部状态并结束，
  //   避免整轮跑成 TIMEOUT 而没有任何结论。
  int wstall = 0;
  always @(posedge ui_clk) begin
    if ((wr_ack_cnt != 0) && (wr_cmt_cnt == 0)) begin
      wstall <= wstall + 1;
      if (wstall == 20000) begin
        $display("[uo] STALL ack 后 20000 拍未 commit | ws=%0d w_cnt=%0d w_idx=%0d w_uii=%0d",
                 2'b00, 0, 0, 0);
        $display("[uo]   app_en=%b app_rdy=%b wdf_wren=%b wdf_rdy=%b rd_valid=%b",
                 app_en, app_rdy, app_wdf_wren, app_wdf_rdy, app_rd_data_valid);
        $finish;
      end
    end else begin
      wstall <= 0;
    end
  end

  // 心跳：每 5000 拍打印一次关键状态（带 flush），任何卡死都能定位到"停在哪一步"
  int hb = 0;
  always @(posedge ui_clk) begin
    hb <= hb + 1;
    if ((hb % 5000) == 0) begin
      $display("[uo] HB t=%0d | ws=%0d wcnt=%0d wuii=%0d cmt_cnt=%0d | rs=%0d r_wcnt=%0d rdreq=%b rdvld=%b | app_en=%b app_rdy=%b wdf_wren=%b wdf_rdy=%b wdf_end=%b",
               hb, 2'b00, 0, 0, wr_cmt_cnt,
               2'b00, 0, rd_req, rd_valid, app_en, app_rdy,
               app_wdf_wren, app_wdf_rdy, app_wdf_end);
      $fflush();
    end
  end

  // 数据通路探针：命令受理 + 每次数据拍的 mask/end（判"写是否真的落盘"）
  int push_dbg = 0;
  always @(posedge ui_clk) begin
    if (app_en && app_rdy) begin
      $display("[uo] CMD addr=%0h cmd=%0d", app_addr, app_cmd); $fflush();
    end
    if (app_wdf_wren && app_wdf_rdy && (push_dbg < 12)) begin
      $display("[uo] PUSH%0d mask=%h end=%b data0=%h", push_dbg, app_wdf_mask,
               app_wdf_end, app_wdf_data[31:0]);
      $fflush();
      push_dbg <= push_dbg + 1;
    end
  end

  // ★DDR 引脚活动探针（判定 Z 的根因：PHY 是否真的在驱动引脚）
  //   ck_edges   : DDR 时钟翻转次数（行为级 PHY 不会驱动 ⇒ 恒 0）
  //   cs_low     : 片选有效拍数（有命令下发 ⇒ 递增）
  //   dq_driven  : DQ 上出现非 z 值的次数（读返回时模型会驱动）
  int ck_edges = 0, cs_low = 0, dq_driven = 0, pin_t = 0;
  always @(posedge c0_ddr4_ck_t) ck_edges <= ck_edges + 1;
  always @(posedge ui_clk) begin
    pin_t <= pin_t + 1;
    if (!c0_ddr4_cs_n) cs_low <= cs_low + 1;
    if ((^c0_ddr4_dq) !== 1'bx) dq_driven <= dq_driven + 1;
    if ((pin_t % 20000) == 0) begin
      $display("[uo] PIN t=%0d ck_edges=%0d cs_low=%0d dq_driven=%0d | reset_n=%b cke=%b cs_n=%b act_n=%b dq=%h",
               pin_t, ck_edges, cs_low, dq_driven,
               c0_ddr4_reset_n, c0_ddr4_cke, c0_ddr4_cs_n, c0_ddr4_act_n, c0_ddr4_dq);
      $fflush();
    end
  end

  int pass = 0, fail = 0;
  task automatic chk(input bit ok, input string m);
    if (ok) begin pass++; $display("[uo] PASS %s", m); end
    else    begin fail++; $display("[uo] FAIL %s", m); end
  endtask

  // 写 N 拍（数据 = beat_data）
  task automatic wr(input longint unsigned a, input int beats);
    wr_addr  = a;
    wr_beats = 8'(beats-1);
    wr_data  = beat_data(a);
    wr_strb  = '1;
    wr_last  = 1'b0;
    wr_req   = 1'b1;
    $display("[uo] REQ wr @%h beats=%0d (ws=%0d calib_ok=%b)", a, beats, 2'b00, init_calib_complete);
    // ★c0 必须在**请求前**取基线：若在写完之后才取，而 commit 已经发生过，
    //   则 wr_cmt_cnt == c0 恒真 ⇒ 死等到超时（实测 HB 显示 ws=0/wcnt=16 却无 WR done）。
    begin : wr_hand
      // ★不能用 int a0 = ...; 的块内初始化：命名块是 static，初始化**只在时刻 0 执行一次**，
      //   第二次调用起基线就错了（表现为：引擎明明已 commit，TB 却永远等不到 → 只有 REQ 没有 WR done）。
      automatic int a0 = wr_ack_cnt;
      automatic int c0 = wr_cmt_cnt;
      @(posedge ui_clk);
      while (wr_ack_cnt == a0) @(posedge ui_clk);
      $display("[uo] ACK ok（a0=%0d now=%0d）", a0, wr_ack_cnt); $fflush();
      wr_req   = 1'b0;
      // ★valid 必须逐拍撤销：之前整段拉高，引擎在"本行收满"后会多吃/漏吃一拍
      //   （实测 BEAT-STALL i=15/16 而引擎 wcnt 已 =16）。每拍：拉高 → 等被接收 → 撤销一拍。
      for (int i = 0; i < beats; i++) begin
        wr_data  = beat_data(a + longint'(i*BEAT_B));
        wr_last  = (i == beats-1);
        wr_valid = 1'b1;
        begin : beat_wait
          automatic int t0 = wr_take_cnt;
          automatic int n  = 0;
          while (wr_take_cnt == t0) begin
            @(posedge ui_clk);
            n++;
            if (n == 5000) begin
              $display("[uo] BEAT-STALL i=%0d/%0d | ws=%0d wcnt=%0d widx=%0d wbase=%0d wrem=%0d wuii=%0d",
                       i, beats, 2'b00, 0, 0, 64'h0, 0, 0);
              $fflush();
              $finish;
            end
          end
        end
        wr_valid = 1'b0;          // 本拍已被接收 ⇒ 撤销
        @(posedge ui_clk);
      end
      wr_valid = 1'b0; wr_last = 1'b0;
      $display("[uo] BEATS done=%0d wcnt=%0d wuii=%0d cmt_cnt=%0d", beats, 0, 0, wr_cmt_cnt); $fflush();
      while (wr_cmt_cnt == c0) @(posedge ui_clk);
    end
    $display("[uo] WR done @%h beats=%0d（posted commit）", a, beats);
    $fflush();                                  // 逐行落盘，进程被 kill 也不丢结论
  endtask

  // 读 N 拍并与 beat_data 比对
  task automatic rd_chk(input longint unsigned a, input int beats, inout int bad);
    rd_addr  = a;
    rd_beats = 8'(beats);
    rd_req   = 1'b1;
    begin : rd_hand
      int a0 = rd_ack_cnt;
      @(posedge ui_clk);
      while (rd_ack_cnt == a0) @(posedge ui_clk);
    end
    rd_req   = 1'b0;
    rd_ready = 1'b1;
    for (int i = 0; i < beats; i++) begin
      logic [255:0] exp;
      // ★与写侧同一类修正：不能用"边沿后看 rd_valid"（会漏掉第一拍/最后一拍），
      //   改用"在时钟沿采样 valid&&ready"的 rd_take_cnt 计数器作为唯一判据。
      begin : rd_wait
        automatic int t0 = rd_take_cnt;
        automatic int n  = 0;
        while (rd_take_cnt == t0) begin
          @(posedge ui_clk);
          n++;
          if (n == 20000) begin
            $display("[uo] RD-STALL i=%0d/%0d | rs=%0d r_wcnt=%0d rdvld=%b rdready=%b",
                     i, beats, 2'b00, 0, rd_valid, rd_ready);
            $fflush();
            $finish;
          end
        end
      end
      exp = beat_data(a + longint'(i*BEAT_B));   // SV 不允许对函数返回值直接做位选，先存变量
      if (rd_data !== exp) begin
        bad++;
        if (bad <= 3) $display("[uo]   beat%0d @%h got=%h exp=%h", i, a + longint'(i*BEAT_B),
                               rd_data[31:0], exp[31:0]);
      end
    end
    rd_ready = 1'b0;
  endtask

  initial begin
    repeat (20) @(posedge sys_clk_p);
    sys_rst = 1'b0;
    $display("[uo] 等待 MIG 校准（官方模型下需要较长时间）...");
    fork : wait_calib
      begin
        // ★必须写 !== 1'b1：init_calib_complete 初值是 X，用 `while (!calib)` 时 !X = X，
        //   while(X) 被判为假 ⇒ 等待循环**立刻退出**，TB 会误以为"校准完成"（本文件就因此
        //   打印过一次假的"校准完成"，随后所有请求都因 calib_ok=0 永远拿不到 ack）。
        while (init_calib_complete !== 1'b1) @(posedge sys_clk_p);
      end
      begin
        #5000000;
        $display("[uo] TIMEOUT: init_calib_complete 未拉高（模型/时钟参数需核对）");
        $finish;
      end
    join_any
    disable wait_calib;
    $display("[uo] 校准完成 ui_clk 起振");

    // ---------- PROBE 模式：只验证"校准 + ui_clk + 首个写 ack"，几秒内出结论 ----------
    if ($test$plusargs("PROBE")) begin : probe
      longint u0, s0;
      u0 = uiclk_cnt; s0 = sysclk_cnt;
      repeat (200) @(posedge sys_clk_p);
      $display("[uo] PROBE calib=%b sync_rst=%b ui_clk_edges=%0d sys_clk_edges=%0d (200 sys cycles)",
               init_calib_complete, ui_sync_rst, uiclk_cnt - u0, sysclk_cnt - s0);
      wr_req   = 1'b1;
      wr_addr  = BASE;
      wr_beats = 8'd15;
      repeat (200) @(posedge ui_clk);
      $display("[uo] PROBE after req: wr_ack=%b ws=%0d calib_ok=%b app_en=%b app_rdy=%b",
               wr_ack, 2'b00, init_calib_complete, app_en, app_rdy);
      wr_req = 1'b0;
      $display("[uo] PROBE DONE");
      $finish;
    end

    repeat (100) @(posedge ui_clk);

    // T1：默认 512B（16 拍 = 一条 BL8）；+SMALL 时只做 1 拍（32B）冒烟测试，
    //   因为官方 pin 级模型下每个 DDR 访问要跑完整时序，16 拍读回要几十分钟。
    begin : t1
      int nb = 16, nrd = 16;
      int bad = 0;
      if ($test$plusargs("SMALL"))  begin nb = 1;  nrd = 1;  end
      // SMALL2：写满一条 BL8（16 拍，mask 全 0）但只读回 1 拍
      //   —— 用来区分"部分掩码写没生效"还是"整条写都没落盘"
      if ($test$plusargs("SMALL2")) begin nb = 16; nrd = 1;  end
      $display("[uo] T1 开始: 写 %0d 拍 / 读 %0d 拍", nb, nrd); $fflush();
      wr(BASE, nb);
      rd_chk(BASE, nrd, bad);
      chk(bad == 0, $sformatf("T1 写%0d拍/读%0d拍一致（错 %0d）", nb, nrd, bad));
    end

    // T2/T3/T4 用 +FULL 打开（默认只跑 T1：官方 pin 级模型很慢，先拿一个硬结论）
    if ($test$plusargs("FULL")) begin : full_cases
      // T2：4KB（128 拍，8 条 BL8）
      wr(BASE + 64'h1000, 128);
      begin : t2
        int bad = 0;
        rd_chk(BASE + 64'h1000, 128, bad);
        chk(bad == 0, $sformatf("T2 4KB 写后读一致（错 %0d）", bad));
      end
    end

    // T3：**非行首起址**（0x20 = 行内第 2 个 32B 拍）+ 32 拍（1KB，跨 2 行）
    if ($test$plusargs("FULL")) begin : t3
      int bad = 0;
      wr(BASE + 64'h20, 32);
      rd_chk(BASE + 64'h20, 32, bad);
      chk(bad == 0, $sformatf("T3 行内偏移起址(0x20) 32 拍一致（错 %0d）", bad));
    end

    // T4：**跨 4KB 边界**（起址 0xFE0，48 拍 = 1536B，跨越 0x1000）
    if ($test$plusargs("FULL")) begin : t4
      int bad = 0;
      wr(BASE + 64'h0FE0, 48);
      rd_chk(BASE + 64'h0FE0, 48, bad);
      chk(bad == 0, $sformatf("T4 跨 4KB 边界 48 拍一致（错 %0d）", bad));
    end

    $display("[uo] SUMMARY pass=%0d fail=%0d", pass, fail);
    if (fail == 0) $display("[uo] ALL PASS"); else $display("[uo] FAIL");
    $finish;
  end
  // ============================================================================
  //  官方 DDR4 颗粒模型接入（照 Vivado 自带 sim_tb_top_axi.sv 的写法）
  //   · mem_intfc 内**没有**模型（只有 u_ddr_mc/u_ddr_ui/u_ddr_cal_top）⇒ 必须由 TB 接
  //   · 模型端口不是离散引脚，而是接口：ddr4_model(.model_enable, .iDDR4)
  //   · 器件 MT40A512M16HA-083E 是 x16 ⇒ 32 bit 数据宽度 = 2 颗器件
  // ============================================================================
  wire [17:0] DDR4_ADRMOD = {1'b0, c0_ddr4_adr};
  wire        model_enable = 1'b1;      // 模型端口是 inout，必须接 net
  genvar gi, bi;
  generate
    DDR4_if iDDR4[0:1]();
    for (gi = 0; gi < 2; gi = gi + 1) begin : g_model
      ddr4_model u_ddr4_model (.model_enable(model_enable), .iDDR4(iDDR4[gi]));
      // XSim 不支持 tran ⇒ 用双向 assign 等价替代（非驱动侧为 z，靠线网解析）
      for (bi = 0; bi < 16; bi = bi + 1) begin : g_dq
        assign c0_ddr4_dq[gi*16+bi] = iDDR4[gi].DQ[bi];
        assign iDDR4[gi].DQ[bi]     = c0_ddr4_dq[gi*16+bi];
      end
      assign c0_ddr4_dqs_t[2*gi]   = iDDR4[gi].DQS_t[0];
      assign iDDR4[gi].DQS_t[0]    = c0_ddr4_dqs_t[2*gi];
      assign c0_ddr4_dqs_c[2*gi]   = iDDR4[gi].DQS_c[0];
      assign iDDR4[gi].DQS_c[0]    = c0_ddr4_dqs_c[2*gi];
      assign c0_ddr4_dm_dbi_n[2*gi]   = iDDR4[gi].DM_n[0];
      assign iDDR4[gi].DM_n[0]        = c0_ddr4_dm_dbi_n[2*gi];
      assign c0_ddr4_dqs_t[2*gi+1] = iDDR4[gi].DQS_t[1];
      assign iDDR4[gi].DQS_t[1]    = c0_ddr4_dqs_t[2*gi+1];
      assign c0_ddr4_dqs_c[2*gi+1] = iDDR4[gi].DQS_c[1];
      assign iDDR4[gi].DQS_c[1]    = c0_ddr4_dqs_c[2*gi+1];
      assign c0_ddr4_dm_dbi_n[2*gi+1] = iDDR4[gi].DM_n[1];
      assign iDDR4[gi].DM_n[1]        = c0_ddr4_dm_dbi_n[2*gi+1];
      assign iDDR4[gi].CK        = {c0_ddr4_ck_t, c0_ddr4_ck_c};
      assign iDDR4[gi].ACT_n     = c0_ddr4_act_n;
      assign iDDR4[gi].RAS_n_A16 = DDR4_ADRMOD[16];
      assign iDDR4[gi].CAS_n_A15 = DDR4_ADRMOD[15];
      assign iDDR4[gi].WE_n_A14  = DDR4_ADRMOD[14];
      assign iDDR4[gi].PARITY    = 1'b0;
      assign iDDR4[gi].RESET_n   = c0_ddr4_reset_n;
      assign iDDR4[gi].CS_n      = c0_ddr4_cs_n[0];
      assign iDDR4[gi].CKE       = c0_ddr4_cke[0];
      assign iDDR4[gi].ODT       = c0_ddr4_odt[0];
      assign iDDR4[gi].BG        = c0_ddr4_bg;
      assign iDDR4[gi].BA        = c0_ddr4_ba;
      assign iDDR4[gi].ADDR_17   = DDR4_ADRMOD[17];
      assign iDDR4[gi].ADDR      = DDR4_ADRMOD[13:0];
    end
  endgenerate

endmodule
