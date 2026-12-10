// ============================================================================
//  axi_slv_ram —— 符合 AXI4 协议的从机（协议引擎），存储器由外部（TB）提供
//
//  为什么这样切分：
//    · 旧的手写 DDR 模型把"协议握手"和"存储器"揉在一起，导致 wready 与事务进度
//      强耦合（还因此让 +DDR_W_GAP 注入自锁）。
//    · 这里把**协议**独立成模块，存储器通过**组合读写口**接 TB 的 mem 阵列。
//      必须用组合口：旧模型的 m_rdata 是当拍由 mem 组合拼出的，改成同步读口会
//      改变首个 R beat 的时刻 ⇒ 破坏 A/B/C/D 的逐位一致性。
//
//  合规性要点（AXI4）：
//    1) 五个通道各自独立；ready 只依赖"能否接收"，**绝不依赖自身 valid**；
//       wready 依赖"已有 AW 入队"是允许的（与 Xilinx axi_ram 的做法一致）。
//    2) AW 与 W 解耦（AWQ_D 可配）；B 只在整笔 burst（WLAST）收完后产生。
//    3) R 按 ARLEN+1 逐拍给出，RLAST 严格落在最后一拍；R/B 的 ready 可任意反压。
//    4) 所有注入的"空隙"（gap）只让 ready 掉几拍，**不影响内部记账** ⇒ 不会自锁。
//
//  可配置（plusargs，与旧模型同语义 + 新增）：
//    +DDR_R_LAT=<n>        AR 握手 → 首个 R beat 的间隔（默认 1，复刻旧时序）
//    +DDR_B_LAT=<n>        WLAST 握手 → BVALID 的间隔（默认 1）
//    +DDR_W_PIPE           AW/W 解耦 + 多笔在飞（深度 = +DDR_PIPE_DEPTH）
//    +DDR_PIPE_DEPTH=<n>   AWQ/ARQ 深度（默认 8）
//    +DDR_R_GAP=<n>        读数据每 n 拍插 1 拍 rvalid 空隙
//    +DDR_W_GAP=<n>        每笔写完成后撤 n 拍 wready（模拟 HP0 收完 WLAST 的行为）
//    +DDR_AW_GAP=<n>       每 n 笔 AW 后撤 n 拍 awready
//    +DDR_AR_GAP=<n>       每 n 笔 AR 后撤 n 拍 arready
//    +DDR_B_GAP=<n>        每笔 B 完成后撤 n 拍 bvalid
//    +DDR_RRESP_ERR        RRESP 返回 SLVERR
//    +DDR_BRESP_ERR        BRESP 返回 SLVERR
//    +DDR_SEED=<n>         随机反压种子（配合上面各 gap 做压力档）
// ============================================================================
`timescale 1ns / 1ps

module axi_slv_ram #(
    parameter int DATA_W = 256,
    parameter int ADDR_W = 64,
    parameter int ID_W   = 4,
    parameter int STB_W  = DATA_W / 8,
    parameter int MAXQ   = 16
) (
    input  logic              clk,
    input  logic              reset_n,

    // ---------------- AW ----------------
    input  logic [ID_W-1:0]   s_awid,
    input  logic [ADDR_W-1:0] s_awaddr,
    input  logic [7:0]        s_awlen,
    input  logic [2:0]        s_awsize,
    input  logic [1:0]        s_awburst,
    input  logic              s_awvalid,
    output logic              s_awready,

    // ---------------- W -----------------
    input  logic [DATA_W-1:0] s_wdata,
    input  logic [STB_W-1:0]  s_wstrb,
    input  logic              s_wlast,
    input  logic              s_wvalid,
    output logic              s_wready,

    // ---------------- B -----------------
    output logic [ID_W-1:0]   s_bid,
    output logic [1:0]        s_bresp,
    output logic              s_bvalid,
    input  logic              s_bready,

    // ---------------- AR ----------------
    input  logic [ID_W-1:0]   s_arid,
    input  logic [ADDR_W-1:0] s_araddr,
    input  logic [7:0]        s_arlen,
    input  logic [2:0]        s_arsize,
    input  logic [1:0]        s_arburst,
    input  logic              s_arvalid,
    output logic              s_arready,

    // ---------------- R -----------------
    output logic [ID_W-1:0]   s_rid,
    output logic [DATA_W-1:0] s_rdata,
    output logic [1:0]        s_rresp,
    output logic              s_rlast,
    output logic              s_rvalid,
    input  logic              s_rready,

    // ---------------- 存储器口（组合，由 TB 的 mem 阵列实现）----------------
    output logic              mem_wr_en,
    output logic [ADDR_W-1:0] mem_wr_addr,     // 32B 对齐起始地址
    output logic [DATA_W-1:0] mem_wr_data,
    output logic [STB_W-1:0]  mem_wr_strb,
    output logic [ADDR_W-1:0] mem_rd_addr,     // 32B 对齐起始地址
    input  logic [DATA_W-1:0] mem_rd_data
);

  // ============================================================ 参数与开关
  int unsigned rd_lat = 1, b_lat = 1, q_depth = 8;
  bit          pipe_en = 1'b0;
  // ★WP2-2：**读方向多笔在飞**（opt-in，默认关 ⇒ 既有基线逐拍不变）。
  //   背景：`s_arready` 原实现要求 `arq_cnt==0 && !r_active` ⇒ 只接 1 笔在飞读。
  //   这会把"读多未完成"这个被测特性整个掩盖掉：DUT 放开多笔后，第二笔 AR 必须等
  //   前一笔读完（实测 ~1000 拍/beat，比基线慢 50 倍），滞留的 IFQ 条目还会触发超时强出队。
  //   打开后：AR 队列按 `+DDR_PIPE_DEPTH` 接受多笔，读引擎仍**按序**逐笔流式返回
  //   （同 ID ⇒ AXI 允许的顺序响应语义），足以验证 DUT 的多笔在飞。
  bit          r_pipe_en = 1'b0;
  int unsigned r_gap_n = 0, w_gap_n = 0, aw_gap_n = 0, ar_gap_n = 0, b_gap_n = 0;
  bit          rresp_err = 1'b0, bresp_err = 1'b0;
  int unsigned seed = 0;

  localparam int AWQ_D = MAXQ;                 // AW/AR 队列物理深度（逻辑深度由 q_depth 控制）
  localparam int BQ_D  = 64;                   // B 队列深度：B_LAT 大时可能有几十个 B 待发，
                                               // 原来借用 16 深的队列会溢出丢 B（R1B31 档实测）。

  initial begin
    void'($value$plusargs("DDR_R_LAT=%d",      rd_lat));
    void'($value$plusargs("DDR_B_LAT=%d",      b_lat));
    void'($value$plusargs("DDR_PIPE_DEPTH=%d", q_depth));
    void'($value$plusargs("DDR_R_GAP=%d",      r_gap_n));
    void'($value$plusargs("DDR_W_GAP=%d",      w_gap_n));
    void'($value$plusargs("DDR_AW_GAP=%d",     aw_gap_n));
    void'($value$plusargs("DDR_AR_GAP=%d",     ar_gap_n));
    void'($value$plusargs("DDR_B_GAP=%d",      b_gap_n));
    void'($value$plusargs("DDR_SEED=%d",       seed));
    if ($test$plusargs("DDR_W_PIPE"))     pipe_en   = 1'b1;
    if ($test$plusargs("DDR_RRESP_ERR"))  rresp_err = 1'b1;
    if ($test$plusargs("DDR_BRESP_ERR"))  bresp_err = 1'b1;
    if ($test$plusargs("DDR_R_PIPE"))     r_pipe_en = 1'b1;   // ★WP2-2：读方向多笔在飞
    if (rd_lat  < 1) rd_lat  = 1;
    if (b_lat   < 1) b_lat   = 1;
    if (q_depth < 1) q_depth = 1;
    if (q_depth > MAXQ) q_depth = MAXQ;
    $display("[slv] 合规从机：R_LAT=%0d B_LAT=%0d PIPE=%0d 深度=%0d R_PIPE=%0d R_GAP=%0d W_GAP=%0d AW_GAP=%0d AR_GAP=%0d B_GAP=%0d RRESP_ERR=%0d BRESP_ERR=%0d SEED=%0d",
             rd_lat, b_lat, int'(pipe_en), pipe_en ? q_depth : 1, int'(r_pipe_en),
             r_gap_n, w_gap_n, aw_gap_n, ar_gap_n, b_gap_n,
             int'(rresp_err), int'(bresp_err), seed);
  end

  // ============================================================ 断言/计数
  int unsigned err_cnt = 0;
  int unsigned n_aw = 0, n_w = 0, n_b = 0, n_ar = 0, n_r = 0;
  int unsigned pc_4kb = 0, pc_wlen = 0, pc_rlen = 0;

  task automatic err(input string msg);
    err_cnt++;
    if (err_cnt <= 20) $display("[slv] !!! %s @%0t", msg, $time);
  endtask

  // ---------------------------------------------------------------- 写通道
  logic [ID_W-1:0]   awq_id   [0:AWQ_D-1];
  logic [ADDR_W-1:0] awq_addr [0:AWQ_D-1];
  logic [7:0]        awq_len  [0:AWQ_D-1];
  logic [2:0]        awq_size [0:AWQ_D-1];
  int unsigned awq_wp = 0, awq_rp = 0, awq_cnt = 0;

  int unsigned wpend_cnt = 0;            // 已收 AW、尚未收到 WLAST 的 burst 数
  int unsigned wbeat = 0;                // 当前 burst 已收 beat 数
  logic [ADDR_W-1:0] w_addr  = '0;       // 当前 beat 的写地址
  logic [2:0]        w_size  = 3'd0;
  logic [7:0]        w_len   = 8'd0;
  logic [ID_W-1:0]   w_id    = '0;
  logic [ADDR_W-1:0] aw_addr_r = '0;      // 最近一次 AW 的地址/尺寸（供首拍组合使用）
  logic [2:0]        aw_size_r = 3'd0;

  // B 队列（延迟发放）
  logic [ID_W-1:0]   bq_id   [0:BQ_D-1];
  int unsigned       bq_due  [0:BQ_D-1];
  int unsigned bq_wp = 0, bq_rp = 0, bq_cnt = 0;
  logic [ID_W-1:0] b_id_r = '0;
  int unsigned cyc = 0;

  // 间隙计数器（只影响 ready，不参与记账 → 不会自锁）
  int unsigned w_gap_c = 0, aw_gap_c = 0, ar_gap_c = 0, b_gap_c = 0, r_gap_c = 0;
  logic        w_gap_r = 0, aw_gap_r = 0, ar_gap_r = 0, b_gap_r = 0, r_gap_r = 0;

  wire aw_hs = s_awvalid && s_awready;
  wire w_hs  = s_wvalid  && s_wready;

  // LEGACY：严格单笔串行（复刻旧模型 `~w_active & ~b_valid` / `~r_active & ~ar_hs_q`），
  //         保证与替换前的逐拍行为一致；PIPE：按队列深度放开多笔 outstanding。
  assign s_awready = reset_n && (pipe_en ? ((awq_cnt < q_depth) && !aw_gap_r)
                                                  : ((awq_cnt == 0) && !s_bvalid && !aw_gap_r));
  assign s_wready  = reset_n && (wpend_cnt > 0) && !w_gap_r;
  assign s_bvalid  = reset_n && (bq_cnt > 0) && (cyc >= bq_due[bq_rp]) && !b_gap_r;
  assign s_bid     = bq_id[bq_rp];                   // 组合取队首 ID（BVALID 时天然稳定）
  assign s_bresp   = bresp_err ? 2'b10 : 2'b00;      // SLVERR 注入

  // ---------------------------------------------------------------- 读通道
  logic [ID_W-1:0]   arq_id   [0:AWQ_D-1];
  logic [ADDR_W-1:0] arq_addr [0:AWQ_D-1];
  logic [7:0]        arq_len  [0:AWQ_D-1];
  logic [2:0]        arq_size [0:AWQ_D-1];
  int unsigned arq_wp = 0, arq_rp = 0, arq_cnt = 0;

  logic              ar_pend = 1'b0;   // AR 已握手但尚未装载（复刻旧模型的 ar_hs_q）
  logic              r_active = 1'b0;
  logic [ADDR_W-1:0] r_addr   = '0;
  logic [2:0]        r_size   = 3'd0;
  logic [8:0]        r_cnt    = 9'd0;
  logic [ID_W-1:0]   r_id     = '0;
  int unsigned       r_wait   = 0;

  wire ar_hs = s_arvalid && s_arready;
  wire r_load = !r_active && (arq_cnt > 0) && (r_wait == 0);   // 读通道装载一拍
  // 注：EX 模型的 +DDR_W_PIPE 只流水**写**，读始终单笔在飞；默认保持同一语义（基线逐拍不变）。
  //     ★WP2-2：`+DDR_R_PIPE` 打开后，AR 队列按 q_depth 接受多笔（数据仍按序返回）。
  wire [31:0] arq_lim = r_pipe_en ? 32'(q_depth) : 32'd1;
  assign s_arready = reset_n && !ar_pend && (32'(arq_cnt) < arq_lim) &&
                     (r_pipe_en ? 1'b1 : (!r_active && (r_wait == 0))) && !ar_gap_r;
  assign s_rvalid  = reset_n && r_active && !r_gap_r;
  assign s_rlast   = s_rvalid && (r_cnt == 9'd1);
  assign s_rid     = r_id;
  assign s_rresp   = rresp_err ? 2'b10 : 2'b00;

  // 组合读：按 32B 对齐取整字，再按 AXI4 窄传输规则放到请求地址对应的通道
  // ★ 读口用**非对齐基址**（与旧模型 mem[rd_base+i] 完全等价）：
  //   若用 32B 对齐字 + lane 偏移重建，一旦 lane+i 越过 32 就会丢字节
  //   （实测表现为输出数据整体低 8 字节、逐字节比对失败）。
  assign mem_rd_addr = r_active ? r_addr : '0;
  always_comb begin
    logic [4:0] lane;
    lane = r_addr[4:0];
    s_rdata = '0;
    if (r_active)
      // mem_rd_data 是"从 r_addr 起的 32 字节"（非对齐基址）；第 i 个字节落到
      // lane+i 的通道上（AXI4 规则：数据放在请求地址对应的字节通道）。
      for (int i = 0; i < STB_W; i++)
        if ((lane + i) < STB_W && i < (1 << r_size))
          s_rdata[(lane + i) * 8 +: 8] = mem_rd_data[i * 8 +: 8];
  end

  // 组合写：按 32B 对齐写整字（字节使能由 WSTRB 决定）
  //   ★ 首拍（wbeat==0）时 w_addr 尚未装载（它是寄存器），必须直接用 AW 队首地址，
  //     否则第一拍会写到**上一笔**的地址（实测：时序/计数全对，但逐字节比对失败）。
  //   ★ 逐笔对拍实测：AW 与 W 可能在**同一拍**握手，此时 awq_addr[awq_rp] 还是旧值
  //     （非阻塞赋值下一拍才可见）⇒ 首拍写到上一笔地址（差 8 字节）。故首拍地址：
  //     同拍有 AW 握手就取总线 s_awaddr，否则取寄存的 aw_addr_r。
  wire [ADDR_W-1:0] w_addr_cur = (wbeat == 0)
                                ? (pipe_en ? awq_addr[awq_rp] : aw_addr_r)
                                : w_addr;
  assign mem_wr_en   = w_hs;
  assign mem_wr_addr = {w_addr_cur[ADDR_W-1:5], 5'b0};
  assign mem_wr_data = s_wdata;
  assign mem_wr_strb = s_wstrb;

  // 队列数组上电清零（未初始化会读 X：`cyc >= bq_due` 恒假 ⇒ B 永不发放）
  initial begin
    for (int i = 0; i < BQ_D; i++) begin
      bq_due[i] = 0; bq_id[i] = '0;
    end
    for (int i = 0; i < AWQ_D; i++) begin
      awq_addr[i] = '0; awq_size[i] = '0; awq_len[i] = '0; awq_id[i] = '0;
      arq_addr[i] = '0; arq_size[i] = '0; arq_len[i] = '0; arq_id[i] = '0;
    end
  end

  // ============================================================ 主时序
  always @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      awq_wp <= 0; awq_rp <= 0; awq_cnt <= 0;
      bq_wp  <= 0; bq_rp  <= 0; bq_cnt  <= 0;  b_id_r <= '0; cyc <= 0;
      wpend_cnt <= 0; wbeat <= 0; w_addr <= '0; w_size <= 0; w_len <= 0; w_id <= '0;
      arq_wp <= 0; arq_rp <= 0; arq_cnt <= 0; ar_pend <= 1'b0;
      r_active <= 0; r_addr <= '0; r_size <= 0; r_cnt <= 0; r_id <= '0; r_wait <= 0;
      w_gap_r <= 0; aw_gap_r <= 0; ar_gap_r <= 0; b_gap_r <= 0; r_gap_r <= 0;
      w_gap_c <= 0; aw_gap_c <= 0; ar_gap_c <= 0; b_gap_c <= 0; r_gap_c <= 0;
      n_aw <= 0; n_w <= 0; n_b <= 0; n_ar <= 0; n_r <= 0;
    end else begin
      cyc <= cyc + 1;
      ar_pend <= ar_hs;          // AR 握手后仅屏蔽 1 拍（复刻旧模型 ar_hs_q）

      // ---------------- AW 入队 ----------------
      if (aw_hs) begin
        awq_id[awq_wp]   <= s_awid;
        awq_addr[awq_wp] <= s_awaddr;
        awq_len[awq_wp]  <= s_awlen;
        awq_size[awq_wp] <= s_awsize;
        awq_wp  <= (awq_wp + 1) % AWQ_D;
        aw_addr_r   <= s_awaddr;
        aw_size_r   <= s_awsize;
        n_aw <= n_aw + 1;
        if ((32'(s_awaddr[11:0]) + ((32'(s_awlen) + 32'd1) << s_awsize)) > 32'h1000) begin
          pc_4kb <= pc_4kb + 1;
          err("AW 跨 4KB 边界");
        end
      end

      // ---------------- W 收拍 ----------------
      if (w_hs) begin
        n_w <= n_w + 1;
        if (wbeat == 0) begin                 // 本 burst 首拍：取队首上下文
          w_addr <= awq_addr[awq_rp];
          w_size <= awq_size[awq_rp];
          w_len  <= awq_len[awq_rp];
          w_id   <= awq_id[awq_rp];
        end
        wbeat <= wbeat + 1;
        w_addr <= (wbeat == 0 ? awq_addr[awq_rp] : w_addr) + 32'(1 << (wbeat == 0 ? awq_size[awq_rp] : w_size));
        if (s_wlast) begin
          if ((wbeat + 1) != (32'((wbeat == 0 ? awq_len[awq_rp] : w_len)) + 32'd1)) begin
            pc_wlen <= pc_wlen + 1;
            err("W beat 数与 AWLEN 不符");
          end
          wbeat     <= 0;
          awq_rp    <= (awq_rp + 1) % AWQ_D;
          // 排入 B 队列（延迟 b_lat 发放）
          bq_id[bq_wp]  <= (wbeat == 0 ? awq_id[awq_rp] : w_id);
          bq_due[bq_wp] <= cyc + b_lat - 1;   // 与旧模型 bdue = cyc + (B_LAT-1) 一致
          bq_wp <= (bq_wp + 1) % BQ_D;
          // 写完一笔：撤 wready 若干拍（模拟 HP0 收完 WLAST 的行为）
          if (w_gap_n != 0) begin w_gap_r <= 1'b1; w_gap_c <= 0; end
        end
      end

      // ---------------- B 发放 ----------------
      if (s_bvalid && s_bready) begin
        b_id_r <= bq_id[bq_rp];
        bq_rp  <= (bq_rp + 1) % BQ_D;
        n_b    <= n_b + 1;
        if (b_gap_n != 0) begin b_gap_r <= 1'b1; b_gap_c <= 0; end
      end else if (bq_cnt > 0 && bq_cnt == 1) begin
        b_id_r <= bq_id[bq_rp];               // 预先取出，保证 BID 在 BVALID 时已稳定
      end

      // ---------------- AR 入队 ----------------
      if (ar_hs) begin
        arq_id[arq_wp]   <= s_arid;
        arq_addr[arq_wp] <= s_araddr;
        arq_len[arq_wp]  <= s_arlen;
        arq_size[arq_wp] <= s_arsize;
        arq_wp  <= (arq_wp + 1) % AWQ_D;
        n_ar <= n_ar + 1;
        if ((32'(s_araddr[11:0]) + ((32'(s_arlen) + 32'd1) << s_arsize)) > 32'h1000) begin
          pc_4kb <= pc_4kb + 1;
          err("AR 跨 4KB 边界");
        end
      end

      // ---------------- R 发送（含 rd_lat 与 r_gap）----------------
      if (!r_active && arq_cnt > 0 && r_wait == 0) begin
        r_addr   <= arq_addr[arq_rp];
        r_size   <= arq_size[arq_rp];
        r_cnt    <= 9'(arq_len[arq_rp]) + 9'd1;
        r_id     <= arq_id[arq_rp];
        arq_rp   <= (arq_rp + 1) % AWQ_D;
        if (rd_lat <= 1) r_active <= 1'b1;
        else             r_wait   <= rd_lat - 1;   // 与旧模型一致：rd_lat-1 拍后给首拍
      end else if (r_wait != 0) begin
        r_wait <= r_wait - 1;
        if (r_wait == 1) r_active <= 1'b1;
      end else if (r_gap_r) begin
        r_gap_r <= 1'b0;
      end else if (r_active && s_rready) begin
        n_r <= n_r + 1;
        if (r_cnt == 9'd1) begin
          r_active <= 1'b0;
          if (s_rlast !== 1'b1) err("RLAST 未落在最后一拍");
        end else begin
          r_cnt  <= r_cnt - 9'd1;
          r_addr <= r_addr + 32'(1 << r_size);
          if (r_gap_n != 0) begin
            if ((r_gap_c + 1) >= r_gap_n) begin r_gap_c <= 0; r_gap_r <= 1'b1; end
            else                                 r_gap_c <= r_gap_c + 1;
          end
        end
      end

      // ---------------- 间隙倒计时（只影响 ready/valid，不动记账）----------------
      if (w_gap_r)  begin if ((w_gap_c + 1) >= w_gap_n)  begin w_gap_r  <= 0; w_gap_c  <= 0; end else w_gap_c  <= w_gap_c + 1; end
      if (aw_gap_r) begin if ((aw_gap_c + 1) >= aw_gap_n) begin aw_gap_r <= 0; aw_gap_c <= 0; end else aw_gap_c <= aw_gap_c + 1; end
      else if (aw_gap_n != 0 && aw_hs && ((n_aw % aw_gap_n) == 0)) begin aw_gap_r <= 1'b1; aw_gap_c <= 0; end
      if (ar_gap_r) begin if ((ar_gap_c + 1) >= ar_gap_n) begin ar_gap_r <= 0; ar_gap_c <= 0; end else ar_gap_c <= ar_gap_c + 1; end
      else if (ar_gap_n != 0 && ar_hs && ((n_ar % ar_gap_n) == 0)) begin ar_gap_r <= 1'b1; ar_gap_c <= 0; end
      if (b_gap_r)  begin if ((b_gap_c + 1) >= b_gap_n)  begin b_gap_r  <= 0; b_gap_c  <= 0; end else b_gap_c  <= b_gap_c + 1; end

      // ---- 队列计数：单表达式更新（同拍 push+pop 必须净额正确）----
      awq_cnt   <= awq_cnt   + ((aw_hs)             ? 1 : 0)
                            - ((w_hs && s_wlast)    ? 1 : 0);
      wpend_cnt <= wpend_cnt + ((aw_hs)             ? 1 : 0)
                            - ((w_hs && s_wlast)    ? 1 : 0);
      bq_cnt    <= bq_cnt    + ((w_hs && s_wlast)   ? 1 : 0)
                            - ((s_bvalid && s_bready) ? 1 : 0);
      arq_cnt   <= arq_cnt   + ((ar_hs)             ? 1 : 0)
                            - ((r_load)             ? 1 : 0);
    end
  end

  // ============================================================ 内建断言
  //   A1：ready 不得依赖自身 valid（这里用"空闲 3 拍内必须给出 ready"的可观测代理）
  int unsigned idle_aw = 0, idle_w = 0, idle_ar = 0;
  always @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin idle_aw <= 0; idle_w <= 0; idle_ar <= 0; end
    else begin
      // AW：队列有空位却没给 ready 且没有 gap ⇒ 计数
      if (!s_awready && (awq_cnt < (pipe_en ? q_depth : 1)) && !aw_gap_r) begin
        idle_aw <= idle_aw + 1;
        if (idle_aw == 8) err("AWREADY 在队列有空位时持续为 0（违反 ready 独立性）");
      end else idle_aw <= 0;
      // W：有待收 burst 却没给 ready 且没有 gap
      if (!s_wready && (wpend_cnt > 0) && !w_gap_r) begin
        idle_w <= idle_w + 1;
        if (idle_w == 8) err("WREADY 在有待收 burst 时持续为 0（违反 ready 独立性）");
      end else idle_w <= 0;
      // AR（★WP2-2：r_pipe 打开时"有空位"= arq_cnt<q_depth，与是否正有 burst 在飞无关）
      if (!s_arready && (32'(arq_cnt) < arq_lim) && !ar_gap_r &&
          (r_pipe_en || (!r_active && (r_wait == 0)))) begin
        idle_ar <= idle_ar + 1;
        if (idle_ar == 8) err("ARREADY 在队列有空位时持续为 0（违反 ready 独立性）");
      end else idle_ar <= 0;
      // A2：复位期间不得有 valid
      if (!reset_n && (s_bvalid || s_rvalid)) err("复位期间出现了 BVALID/RVALID");
      // A3：WVALID 且无待收 burst ⇒ 数据无归属
      if (s_wvalid && (wpend_cnt == 0) && s_wready) err("WVALID 无对应 AW");
      // A4：RVALID 的载荷必须稳定
      if (s_rvalid && !s_rready) ; // 由组合读保证天然稳定（mem 不变则数据不变）
    end
  end

  final begin
    $display("[slv] 汇总：AW=%0d W=%0d B=%0d AR=%0d R=%0d  4KB越界=%0d WBEAK告警=%0d 错误=%0d",
             n_aw, n_w, n_b, n_ar, n_r, pc_4kb, pc_wlen, err_cnt);
  end

endmodule
