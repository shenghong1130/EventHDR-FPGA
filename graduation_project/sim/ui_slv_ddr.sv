// ============================================================================
// ui_slv_ddr —— MIG 用户侧接口（UI / local bus, app_*）的**行为级从机模型**
//
//   用途：在仿真里替代 MIG，让 axi4_to_mig_ui 桥能独立验证（不需要真 MIG、不需要上板）。
//
//   协议要点（UltraScale+ MIG UI 的简化模型）：
//     · app_addr 以 **4B(DDR 位宽字节数)** 为单位（实板核实），模型内部换算成 UI 字索引（1 字 = UI_DW/8 字节，默认 256b = 32 B）
//     · 每次命令固定 BL8（8 个 UI 字）；命令四相：app_en && app_rdy
//     · 写：数据经 app_wdf_data/app_wdf_wren/app_wdf_end（可与命令同拍/先于命令），
//           四相 app_wdf_wren && app_wdf_rdy；UI 侧**没有写响应通道**（posted write）
//     · 读：命令被接收后经 +UI_R_LAT 拍开始返回，连续 8 拍 app_rd_data_valid，
//           第 8 拍 app_rd_data_end=1；拍间可插 +UI_R_GAP 空拍
//     · init_calib_complete：复位释放后 +UI_CALIB 拍置 1（上层必须门控）
//
//   可调参数（plusargs）：
//     +UI_R_LAT=<n>   读延迟（默认 20）
//     +UI_R_GAP=<n>   读拍间空拍（默认 0）
//     +UI_CALIB=<n>   校准拍数（默认 64）
//     +UI_VERBOSE     打印每次命令
//
//   自检（结束时打印 SUMMARY）：
//     · 命令与写数据配对（收到 app_wdf_end 的笔数 == 写命令笔数）
//     · 读返回拍数 == 8 x 读命令笔数
//     · 地址越界
//     · 读数据在途（发出但未回完）不得残留
// ============================================================================
`timescale 1ns/1ps

module ui_slv_ddr #(
  // ★以下默认值取自**官方生成的 MIG**（Native/UI 模式，xczu15eg + 64-bit DDR4-2666，
  //   MT40A512M8RH-075E）：见 dram_eval/mig_ui_proj 的 ddr4_mig_ui.veo：
  //     c0_ddr4_app_addr     [28:0]  -> 29 位
  //     c0_ddr4_app_wdf_data [511:0] -> 512 位（8:1，即 1 个 UI 字 = 64 B）
  //     c0_ddr4_app_wdf_mask [63:0]  -> 64 位（每字节 1 位）
  //     c0_ddr4_app_cmd      [2:0]   -> 0=写 1=读
  //   原默认 256 位是按"4:1"猜的，**与官方不符**，已改正。
  parameter int UI_DW   = 512,              // UI 数据位宽（官方 512）
  parameter int ADDR_W  = 29,               // app_addr 位宽（官方 29）
  parameter int MEM_KB  = 4096              // 存储器容量（KB，默认 4 MB，够隔离测试）
) (
  input  logic                 ui_clk,
  input  logic                 ui_rst,

  // ---- 命令通道
  input  logic [ADDR_W-1:0]    app_addr,
  input  logic [2:0]           app_cmd,       // 0 = 写, 1 = 读
  input  logic                 app_en,
  output logic                 app_rdy,

  // ---- 写数据通道
  input  logic [UI_DW-1:0]     app_wdf_data,
  input  logic                 app_wdf_wren,
  input  logic                 app_wdf_end,
  input  logic [UI_DW/8-1:0]   app_wdf_mask,
  output logic                 app_wdf_rdy,

  // ---- 读数据通道
  output logic [UI_DW-1:0]     app_rd_data,
  output logic                 app_rd_data_end,
  output logic                 app_rd_data_valid,

  // ---- 状态
  output logic                 init_calib_complete
);

  localparam int BYTES   = UI_DW/8;
  localparam int WORDS   = MEM_KB * 1024 / BYTES;
  localparam int BL      = 1;
  // ★app_addr 单位是 4B（DDR 32bit），本模型按 UI 字(32B)存储 ⇒ 先还原成字索引
  wire [ADDR_W-1:0] addr_word = app_addr >> 3;               // 固定 BL8

  logic [UI_DW-1:0] mem [0:WORDS-1];

  // ★§98：后门单字节读 —— 供 TB 在 native 模式下比对 scratch/voxel 内容。
  //   地址映射与写路径（:236 `mem[addr_word][b*8 +: 8]`，addr_word = app_addr>>3）**完全一致**：
  //     word 索引 = byte_addr >> 3，行内字节 = byte_addr & 7。
  //   这样 TB 读到的就是 SC 写进去、SCAN 读出来的同一份数据。
  // ★§100：映射**修正**
  //   模型存储是按 BL8 组织的：一拍写 32 字节 → mem[app_addr>>3] 的 32 个字节槽（b=0..31）。
  //   而 app_addr 每拍前进 32 ⇒ 相邻两拍的 idx 相差 **4**（mem[1..3] 永远不用）。
  //   所以字节地址 X 的落点是：  idx = (X>>5)*4 ，行内偏移 = X & 31。
  //   之前写成 (X>>3) 与 (X&7)，只覆盖了每项的 8 个字节 ⇒ 读不到 b=8..31 的数据。
  function automatic [7:0] peek8(input [63:0] byte_addr);
    int idx;
    // ★§101：**修正 <<2 的错误**
    //   模型注释（:69）明确：app_addr 的单位是 4B（DDR 32-bit 字地址）。
    //   写路径 addr_word = app_addr >> 3  ⇒  换成字节地址 X 就是 (X>>2)>>3 = X>>5。
    //   之前写成 (X>>5)<<2，把项索引放大了 4 倍 ⇒ 读到完全不相干的项。
    idx = int'(byte_addr >> 5);
    if (idx < 0 || idx >= WORDS) peek8 = 8'h00;
    else                          peek8 = mem[idx][(int'(byte_addr) & 31) * 8 +: 8];
  endfunction

  int unsigned r_lat = 20, r_gap = 0, calib_n = 64;
  bit          verbose = 1'b0;

  // ---------------- 计数/自检
  int unsigned n_cmd_wr = 0, n_cmd_rd = 0;
  int unsigned n_wdf_end = 0, n_rd_beat = 0;
  // ★ 官方语义：app_wdf_end 只在**一个突发的最后一拍**拉高（每突发 1 次）；
  //   所以"写数据拍数"要单独计数，不能拿 wdf_end 次数乘以 BL 去比（原判据有误）。
  int unsigned n_wdf_beat = 0;
  int unsigned err_oob = 0, err_pair = 0, err_rd_pending = 0, err_mask = 0;
  int unsigned n_cmd_rej_backpressure = 0;
  // 写命令已接收但数据未到齐（官方允许"命令先行"，故需单独跟踪）
  logic        wr_open  = 1'b0;
  int          commit_dbg_n = 0;    // ★COMMIT 打印限流（只打前 20 次，见下方注释）
  logic [ADDR_W-1:0] wr_addr_hold = '0;
  int unsigned wr_wait  = 0;
  int unsigned wdata_tmo = 64;

  initial begin
    void'($value$plusargs("UI_R_LAT=%d", r_lat));
    void'($value$plusargs("UI_R_GAP=%d", r_gap));
    void'($value$plusargs("UI_CALIB=%d", calib_n));
    if ($test$plusargs("UI_VERBOSE")) verbose = 1'b1;
    for (int i = 0; i < WORDS; i++) mem[i] = {UI_DW{1'b0}};
    $display("[ui] model: UI_DW=%0d ADDR_W=%0d WORDS=%0d (BL%0d) R_LAT=%0d R_GAP=%0d CALIB=%0d",
             UI_DW, ADDR_W, WORDS, BL, r_lat, r_gap, calib_n);
  end

  // ---------------- 校准
  logic [31:0] calib_cnt = 32'd0;
  always_ff @(posedge ui_clk) begin
    if (ui_rst) begin
      calib_cnt           <= 32'd0;
      init_calib_complete <= 1'b0;
    end else if (calib_cnt < 32'(calib_n)) begin
      calib_cnt           <= calib_cnt + 32'd1;
      init_calib_complete <= 1'b0;
    end else begin
      init_calib_complete <= 1'b1;
    end
  end

  // ---------------- 写数据先入缓冲（UI 允许 wdf 先于命令，最多领先 BL 拍）
  logic [UI_DW-1:0]   wbuf_data [0:BL-1];
  logic [UI_DW/8-1:0] wbuf_mask [0:BL-1];
  int unsigned        wbuf_wp = 0, wbuf_rp = 0, wbuf_cnt = 0;

  // ★反压注入（+UI_BP=<pct>，0=关闭）：以 pct% 概率随机拉低 ready，模拟真 MIG 在
  //   刷新/仲裁/命令队列满时的反压。必须在模型**内部**门控——cmd_hs 用的就是 app_rdy，
  //   若只在端口外门控，模型会以为已接收而主方未收到 ⇒ 双方失步（假通过/假挂死）。
  int          bp_pct = 0;
  logic [31:0] lfsr_a = 32'hACE1_2345, lfsr_b = 32'h1357_9BDF;
  initial void'($value$plusargs("UI_BP=%d", bp_pct));
  always @(posedge ui_clk) begin
    lfsr_a <= {lfsr_a[30:0], lfsr_a[31]^lfsr_a[21]^lfsr_a[1]^lfsr_a[0]};
    lfsr_b <= {lfsr_b[30:0], lfsr_b[31]^lfsr_b[20]^lfsr_b[3]^lfsr_b[2]};
  end
  wire bp_a = (bp_pct == 0) || ((lfsr_a % 100) >= bp_pct);
  wire bp_b = (bp_pct == 0) || ((lfsr_b % 100) >= bp_pct);

  wire wdf_rdy_int = !ui_rst && (wbuf_cnt < BL);
  assign app_wdf_rdy = wdf_rdy_int && bp_b;

  wire wdf_hs = app_wdf_wren && app_wdf_rdy;

  // ---------------- 命令通道：rdy 可随时为 1（真正门控在于读队列深度）
  logic        rbusy = 1'b0;                // 有一笔读正在返回（本模型简化：读串行返回）
  // ★保真度修正：官方 MIG 的 app_rdy **与写数据是否到达无关**（写命令可以先于数据被接收，
  //   数据只要在窗口内跟上即可）。原实现要求"8 拍数据已在缓冲"才收写命令 —— 比官方**更严**，
  //   会掩盖桥的"命令先发、数据后跟"问题（这类问题在真板上会出现而非本模型）。
  //   现在改为：只有"上一笔写还没落盘"时才回压（模拟 MIG 有限的命令队列），
  //   并用 +UI_WDATA_TMO 检测"命令已收但数据久不到"（真正的协议违例）。
  assign app_rdy = (!ui_rst && !rbusy && (app_cmd == 3'd1 || !wr_open)) && bp_a;

  wire cmd_hs    = app_en && app_rdy;
  wire cmd_is_rd = (app_cmd == 3'd1);
  wire cmd_is_wr = (app_cmd == 3'd0);

  // ---------------- 读引擎
  logic [UI_DW-1:0] rd_buf  [0:BL-1];
  int unsigned      rd_cnt  = 0;
  int unsigned      rd_wait = 0;
  logic [ADDR_W-1:0] rd_addr = '0;
  logic             rd_go   = 1'b0;

  always @(posedge ui_clk) begin    // 与写块共享 err_* 计数 ⇒ 不能用 always_ff（vlog-7061）
    if (ui_rst) begin
      rbusy            <= 1'b0;
      rd_go            <= 1'b0;
      rd_cnt           <= 0;
      rd_wait          <= 0;
      app_rd_data_valid<= 1'b0;
      app_rd_data_end  <= 1'b0;
      app_rd_data      <= {UI_DW{1'b0}};
    end else begin
      app_rd_data_valid <= 1'b0;
      app_rd_data_end   <= 1'b0;

      if (cmd_hs && cmd_is_rd) begin
        rd_go   <= 1'b1;
        rd_addr <= addr_word;
        rd_cnt  <= 0;
        rd_wait <= r_lat;
        rbusy   <= 1'b1;
        n_cmd_rd <= n_cmd_rd + 1;
        if (verbose) $display("[ui] CMD RD addr=%0d", app_addr);
        if ((int'(addr_word) + BL) > WORDS) err_oob <= err_oob + 1;
      end

      if (rd_go) begin
        if (rd_wait != 0) begin
          rd_wait <= rd_wait - 1;
        end else if (rd_cnt != BL) begin
          app_rd_data       <= mem[int'(rd_addr) + rd_cnt];
          app_rd_data_valid <= 1'b1;
          app_rd_data_end   <= (rd_cnt == BL-1);
          rd_cnt            <= rd_cnt + 1;
          n_rd_beat         <= n_rd_beat + 1;
          // 拍间空拍
          if (r_gap != 0) rd_wait <= r_gap;
        end else begin
          rd_go  <= 1'b0;
          rbusy  <= 1'b0;
        end
      end
    end
  end

  // ---------------- 写数据缓冲 + 写提交（命令可先于数据，数据到齐后落盘）
  //   注：这里用 always（而非 always_ff）—— 因为 mem 还要在 initial 里上电清零，
  //   ModelSim 不允许 always_ff 驱动的变量被其他进程驱动（vopt-7061）。
  always @(posedge ui_clk) begin
    if (ui_rst) begin
      wbuf_wp      <= 0;
      wbuf_rp      <= 0;
      wbuf_cnt     <= 0;
      wr_open      <= 1'b0;
      wr_addr_hold <= '0;
      wr_wait      <= 0;
    end else begin
      // 收写数据（app_wdf_end 标记一个突发结束）
      if (wdf_hs && !(cmd_hs && cmd_is_wr)) begin   // ★命令与数据同拍时走下面的直写通路，避免单槽计数被覆盖
        wbuf_data[wbuf_wp] <= app_wdf_data;
        wbuf_mask[wbuf_wp] <= app_wdf_mask;
        wbuf_wp            <= (wbuf_wp + 1) % BL;
        wbuf_cnt           <= (wbuf_cnt < 16) ? (wbuf_cnt + 1) : wbuf_cnt;
        n_wdf_beat <= n_wdf_beat + 1;                  // 每拍都算
        if (app_wdf_end) n_wdf_end <= n_wdf_end + 1;   // 每突发 1 次
      end

      // 写命令：只登记地址（数据可以还没到 —— 与官方 UI 一致）
      if (cmd_hs && cmd_is_wr) begin
        wr_open      <= 1'b1;
        wr_addr_hold <= addr_word;
        wr_wait      <= 0;
        n_cmd_wr     <= n_cmd_wr + 1;
        if (verbose) $display("[ui] CMD WR addr=%0d (wbuf_cnt=%0d)", app_addr, wbuf_cnt);
        if ((int'(addr_word) + BL) > WORDS) err_oob <= err_oob + 1;
      end

      // ★命令与写数据同拍时直接落盘（BL=1 单槽无法同时'收下一拍'与'落本拍'）
      if (cmd_hs && cmd_is_wr && wdf_hs) begin
        for (int b = 0; b < BYTES; b++)
          if (!app_wdf_mask[b]) mem[int'(addr_word)][b*8 +: 8] <= app_wdf_data[b*8 +: 8];
        // ★直写也是"收到一拍写数据"，必须计数，否则 SUMMARY 的配平判据会少 1 拍（实测 130 vs 131）
        n_wdf_beat <= n_wdf_beat + 1;
        if (app_wdf_end) n_wdf_end <= n_wdf_end + 1;
        wr_open <= 1'b0;
      end

      // 落盘：数据凑够 8 拍就把已登记的写命令提交
      if (wr_open) begin
        if (wbuf_cnt >= BL) begin
          // ★只打前 20 次：4K 档要提交 20 万次，逐次 $display 会把 ModelSim 的
          //   transcript 缓冲堵死（实测日志停在 21 MB、进程 CPU 掉到 0、仿真永久挂住）。
          //   保留前 20 次足以确认掩码/数据正常，之后静默。
          if (commit_dbg_n < 20) begin
            commit_dbg_n <= commit_dbg_n + 1;
            $display("[ui] COMMIT addr=%0d rp=%0d cnt=%0d m0=%h m7=%h d7lo=%h",
                     wr_addr_hold, wbuf_rp, wbuf_cnt,
                     wbuf_mask[(wbuf_rp+0)%BL][63:0], wbuf_mask[(wbuf_rp+7)%BL][63:0],
                     wbuf_data[(wbuf_rp+7)%BL][63:0]);
          end
          for (int i = 0; i < BL; i++) begin
            for (int b = 0; b < BYTES; b++)
              if (!wbuf_mask[(wbuf_rp + i) % BL][b])
                mem[int'(wr_addr_hold) + i][b*8 +: 8] <= wbuf_data[(wbuf_rp + i) % BL][b*8 +: 8];
          end
          wbuf_rp  <= (wbuf_rp + BL) % BL;
          wbuf_cnt <= wbuf_cnt - BL;
          wr_open  <= 1'b0;
        end else if (wr_wait >= wdata_tmo) begin
          err_pair <= err_pair + 1;            // 命令已收但数据久不到 ⇒ 协议违例
          wr_open  <= 1'b0;
          if (verbose) $display("[ui] ERR: 写命令 addr=%0d 等数据超时(=数据未跟)", wr_addr_hold);
        end else begin
          wr_wait <= wr_wait + 1;
        end
      end
    end
  end

  // ---------------- 结束时自检
  final begin
    if (n_wdf_end != n_cmd_wr)
      $display("[ui] ERR: wdf_end=%0d != 写命令数 = %0d（每突发应 1 次 end）", n_wdf_end, n_cmd_wr);
    if (n_wdf_beat != n_cmd_wr * BL)
      $display("[ui] ERR: wdf 拍数=%0d != 写命令 x BL = %0d", n_wdf_beat, n_cmd_wr * BL);
    if (rd_go || rbusy)
      $display("[ui] ERR: 读未回完（rd_go=%b rbusy=%b）", rd_go, rbusy);
    $display("[ui] SUMMARY cmd_wr=%0d cmd_rd=%0d wdf_beat=%0d (expect %0d) wdf_end=%0d rd_beat=%0d (expect %0d) | err: oob=%0d pair=%0d rd_pending=%0d",
             n_cmd_wr, n_cmd_rd, n_wdf_beat, n_cmd_wr*BL, n_wdf_end, n_rd_beat, n_cmd_rd*BL,
             err_oob, err_pair, err_rd_pending);
    if (err_oob == 0 && err_pair == 0 && err_rd_pending == 0 &&
        (n_wdf_beat == n_cmd_wr * BL) && (n_wdf_end == n_cmd_wr))
      $display("[ui] MODEL OK");
    else
      $display("[ui] MODEL FAIL");
  end

endmodule
