// ============================================================================
// mig_ui_master —— MIG native UI（local bus）主控
//
//   ★语义（官方证据，勿改）：
//     · UI 数据宽度 = 8 × DQ；本板 DDR4_DataWidth=32 ⇒ UI_DW=256 bit = 32 B
//     · **1 条命令 = 1 个 UI 字**（BL8 = 8 beats × 32 bit = 256 bit = 1 ui_clk）
//       官方 ddr4_v2_2_ddr4_traffic_generator.sv:283-291：app_wdf_end = wr_en
//     · app_addr 单位 = DDR 位宽字节数（32bit ⇒ 4 B）⇒ app_addr = byte_addr >> 2（实板核实）
//
//   ★写时序：**命令先行**（每拍严格一条命令，被受理后才推该拍数据）
//       历史教训：命令与数据同拍 + 每拍重复发命令 ⇒ 模型侧出现"同一地址两条 WR、
//       却一次 COMMIT 都没有"（实测 SC 读回全 X）。命令只发一次、数据单独握手。
//
//   ★读时序：命令相 → 等 app_rdy → 等 rd_data_valid → 交给前端（valid 保持到 ready）
//
//   前端接口（与 axi_master_mux_multi 的 ui_* 一致）：
//     beats = count-1；请求为电平(保持到 ack)；wr_ready 与 accept 条件逐项一致
// ============================================================================
`timescale 1ns/1ps

module mig_ui_master #(
  parameter int ADDR_W = 64,
  parameter int BEAT_B = 32,        // 前端拍字节数（= UI 字字节数）
  parameter int UI_DW  = 256,       // MIG UI 数据宽度
  parameter int UI_AW  = 29
) (
  input  logic                  clk,
  input  logic                  reset_n,

  // ---------------- 前端读（32 B/拍）
  input  logic                  rd_req,
  input  logic [ADDR_W-1:0]     rd_addr,
  //  ★§159 第 1 步：读拍数位宽 8 -> 20
  //    原设计每次读请求只传"一段"（seg_len ≤ 128，受 4 KB 边界约束），8 位够用。
  //    现改为传**整笔余量**（rd_rem_q，扫描时 = total_beats = 300,000 拍），8 位装不下。
  //    20 位 = 1,048,576 拍，覆盖 9.6 MB 的 300,000 拍。
  //    收益：一次请求连续发完整笔，不再每 129 条命令就停下来等一次往返
  //          （实测 [gate] r_todo=0 占 45% 就是这个造成的）。
  input  logic [19:0]           rd_beats,     // count-1
  output logic                  rd_ack,
  output logic                  rd_valid,
  output logic [BEAT_B*8-1:0]   rd_data,
  output logic                  rd_last,
  input  logic                  rd_ready,

  // ---------------- 前端写（32 B/拍）
  input  logic                  wr_req,
  input  logic [ADDR_W-1:0]     wr_addr,
  input  logic [7:0]            wr_beats,     // count-1
  output logic                  wr_ack,
  input  logic                  wr_valid,
  input  logic [BEAT_B*8-1:0]   wr_data,
  input  logic [BEAT_B-1:0]     wr_strb,
  input  logic                  wr_last,
  output logic                  wr_ready,
  output logic                  wr_commit,

  // ---------------- MIG native UI
  output logic [UI_AW-1:0]      app_addr,
  output logic [2:0]            app_cmd,       // 0=写 1=读
  output logic                  app_en,
  input  logic                  app_rdy,
  output logic [UI_DW-1:0]      app_wdf_data,
  output logic                  app_wdf_wren,
  output logic                  app_wdf_end,
  output logic [UI_DW/8-1:0]    app_wdf_mask,  // 1 = 屏蔽
  input  logic                  app_wdf_rdy,
  input  logic [UI_DW-1:0]      app_rd_data,
  input  logic                  app_rd_data_end,
  input  logic                  app_rd_data_valid,
  input  logic                  init_calib_complete
);

  localparam int SB = $clog2(BEAT_B);
  // ★app_addr 单位 = DDR 位宽字节数(32bit DDR4 ⇒ 4B)，不是 UI 字：见实板工程 README §8.2
  localparam int SA = SB - 3;               // 字节地址 → app_addr：byte>>2          // 32 B ⇒ 5

  // ================================================================ 状态
  typedef enum logic [1:0] { W_ID, W_CMD, W_DATA } ws_t;

  ws_t ws;

  logic [ADDR_W-1:0] w_addr;
  logic [7:0]        w_rem;

  logic              rd_ack_q, wr_ack_q, wr_cmt_q;

  // ============ 读机（按官方 MIG UI 规范给足压力：app_rdy 有效即发，不自我限流）
  //   官方语义（文件头 :4-14）：
  //     · 1 命令 = 1 UI 字（BL8 = 8 beats × 32bit = 256bit = 1 ui_clk）
  //     · app_rd_data 无 ID、严格 in-order、**没有 ready 反压**
  //   ⇒ UI 接口上不存在"长 burst"，唯一提速手段是多笔在飞；
  //     且必须自备输出 FIFO 接住每一拍 valid（否则数据直接丢）。
  //   原实现 R_CMD→R_GET→R_OUT 逐拍串行：每 32 B 付一次完整 MIG 往返，
  //   R_LAT=20 ui_clk 一拍都摊不掉 ⇒ 实测 8.03 拍/读拍。
  //
  //   ★rd_last 保持原语义：r_rem 是"还剩几拍要收"，收到 0 时那一拍即最后一拍。
  //     （上一版改成 r_got/r_total 对比，实测在 T_SCANQUANT 量化阶段死锁，故退回。）
  logic [ADDR_W-1:0]   r_addr;      // 下一条命令的地址
  logic [19:0]         r_todo;      // 还没发出的命令数（§159 第 1 步：8->20）
  logic [19:0]         r_rem;       // 还没收到的拍数（0 = 下一拍是最后一拍）（8->20）
  //  ★§159 第 4 步：在飞计数 3 -> 5 位
  //    第 3 步实测：of_ovf=0（32 深 FIFO 完全够用）、scan_valid 与 rdvalid 只差 1 拍
  //    ⇒ 数据通路是干净的，rd_cnt 只到 155,277 纯粹是**吞吐被限流卡住**：
  //      r_pend 恒为 4（限流满），MIG 读延迟约 20 拍 ⇒ 吞吐 4/20 = 20%
  //      实测 en=157,861/805,435 拍 = 19.6%，与理论吻合。
  //    扩到 5 位（0~31）后可以把限流放到 16 ⇒ 理论吞吐 16/20 = 80%。
  //    安全性：最坏情况 FIFO 积压 16 拍 < OF_D=32，且 of_ovf 探针会直接暴露。
  logic [4:0]          r_pend;      // 已发未收的命令数（§159：3->5）
  logic                r_act;       // 本请求进行中

  // ★★§110（2026-10-31）：输出 FIFO 深度 4 → 32
  //   背景：2026-10-29 的 3d9879f「读机改多笔在飞」把读命令并发化（r_pend 可达 2），
  //   但输出 FIFO 还是 4 深 ⇒ 扛不住 MIG 的读延迟并发返回。
  //
  //   缺陷机理（真实 bug，整板 TB 实测）：
  //     · r_of_room 只在**发命令前**检查 of_cnt 有没有空间
  //     · 但数据是 20~30 拍后才返回的，这期间前端可能没取走 ⇒ of_cnt 已满
  //     · 返回侧 if (app_rd_data_valid) **无任何保护**，照样写、照样 of_cnt+1
  //     · of_cnt 3 位 ⇒ 满 7 后回绕到 0 ⇒ rd_valid 与实际数据彻底错位
  //
  //   实测证据（整板 TB，SCRATCH_NATIVE=1 走 MIG native UI）：
  //     [ui]   rdvalid = 300000   ← MIG 全量返回（= total_beats）
  //     [scan] rd_cnt  = 189900   ← absmax_quant 只收到 63%
  //            差 110100 拍（36.7%）被吞
  //     rb_cnt=0 / rb_v=0 / q_vld=0  ⇒ 读缓冲根本没被占，说明下游没收到
  //     abs.state 卡在 S_SCAN(1) → scan_done 永不置位 → T_SCANQUANT 出不去
  //                                   → event_int8 一笔不写
  //
  //   为什么主回归没抓到：A 档/B 档用默认 SCRATCH_NATIVE=0（scratch 走 m_axi
  //   → PS DDR），**根本不经过本模块**；只有整板 TB 会走这条路。
  //
  //   深度取 32：MIG UI 读延迟按 20~30 拍估，前端消费约 63% 速率，32 深可吸收突发。
  //  ★§159 第 5 步：深度 32 -> 64
  //    第 4 步实测：r_pend<16 时 of_cnt 长期卡在 31（满）、of_ovf=38,836
  //    ⇒ 16 笔在飞 × 平均 2 拍积压 ≈ 32 拍，刚好顶到 32 深的边界。
  //    加深到 64 给突发留一倍余量；代价 +32×(256b+1b) ≈ 1,024 FF（可忽略）。
  //    OF_AW = $clog2(OF_D) 自动 5->6，of_cnt 自动 6->7 位，无需其它改动。
  localparam int OF_D = 64;         // 输出 FIFO 深度（4 -> 32 -> 64，见上）
  localparam int OF_AW = $clog2(OF_D);   // 地址位宽 = 5
  logic [BEAT_B*8-1:0] of_data [0:OF_D-1];
  logic                of_last [0:OF_D-1];
  logic [OF_AW-1:0]    of_wp, of_rp;
  logic [OF_AW:0]      of_cnt;           // 比地址多 1 位（能表示 0..OF_D）
  logic [31:0]         of_ovf_cnt;       // 溢出计数（0 才正常；非 0 说明深度仍不够）

  // ================================================================ 命令/数据
  wire ready_ok = init_calib_complete;

  wire w_cmd_ph  = (ws == W_CMD);
  wire w_data_ph = (ws == W_DATA);

  wire w_cmd_take  = w_cmd_ph && app_rdy;
  wire w_data_take = w_data_ph && wr_valid && app_wdf_rdy;

  // 读命令相：命令 FIFO 有余量就发（不自我限流；true MIG 的 app_rdy 会自然背压）
  //  ★§159 第 6 步（根因修复）：门槛留一半给"在飞必回"的数据
  //
  //    第 5 步实测的配平账（完全吻合）：
  //      of_ovf = 38,816
  //      rd_cnt = 261,184
  //      合计   = 300,000  ← MIG 全发了，丢的正好是 of_ovf
  //    且 OF_D 从 32 加深到 64 只让 of_ovf 从 38,836 变 38,816（几乎没变）
  //    ⇒ **不是深度问题**，是流控门槛位置错了。
  //
  //    机理：原来 `of_cnt < OF_D`（满了才停发命令），但 MIG 读延迟 20~30 拍
  //    ⇒ 命令发出去时 FIFO 还"有空"，数据回来时已经满了 ⇒ 必然溢出。
  //    这就好比"看到仓库满了才停止发货，但已经在路上的货还是会到"。
  //
  //    修法：门槛设在 OF_D/2（32/64 的一半），把另一半空间预留给
  //    「已发命令必回」的数据。稳态吞吐不变（受 100 MHz 消费速率限制），
  //    但消除溢出 ⇒ rd_cnt 能到 total_beats。
  //  ★§159 第 7 步（credit-based 流控，根因修复）
  //
  //    前六步的实测把机理逼到唯一解释：
  //      · of_ovf + rd_cnt 每次精确等于 300,000 ⇒ MIG 全发了、丢的正好是 of_ovf
  //      · OF_D 32→64 只让 of_ovf 从 38,836 变 38,816（深度无用）
  //      · 门槛 OF_D → OF_D/2 也没用（of_cnt 被压到 31，of_ovf 不变）
  //      · 但 r_pend<4 时 of_ovf=0（生产不超前就零溢出）
  //
  //    根因：`r_of_room` 只看「已收到的」(of_cnt)，**没算「已发未收的」(r_pend)**。
  //    发命令那一刻 FIFO 有空，但 r_pend 笔命令的数据 20~30 拍后必然回来，
  //    那时 FIFO 已满 ⇒ 只能丢。这就是「看到仓库满了才停发货，但路上的货还是会到」。
  //
  //    修法（AXI/DMA 标准 credit 流控）：把在飞命令占用的空间**预先记账**。
  //      of_cnt + r_pend ≥ OF_D 时就停发 ⇒ 在飞数据回来时一定有位置。
  //
  //    位宽安全：of_cnt 7 位(0~64) + r_pend 5 位(0~31) = 最大 95，7 位可表示。
  //    副作用：r_pend 峰值会从 16 降到 (OF_D - of_cnt)，吞吐受消费速率限制不变。
  //
  //    ★★注意：必须拆成两个信号，不能共用！
  //      r_of_room   —— 给**写入路径**用：只问「FIFO 真的还有物理空间吗」。
  //                     若这里也用 credit 判断，则 of_cnt+r_pend≥OF_D 时
  //                     连**已经返回**的数据都不写入 ⇒ 直接丢 ⇒ 比原缺陷更糟。
  //      r_credit_ok —— 给**发命令路径**用：把在飞命令的数据空间预先记账。
  // ??171???????????????? of_cnt<OF_D??? pop ???? ? ???
  wire             r_out_now = (of_cnt != '0) && rd_ready;
  wire r_of_room   = ((of_cnt - (r_out_now ? 1'b1 : 0)) < (OF_AW+1)'(OF_D));              // 写入：物理空间
  wire r_credit_ok = ((of_cnt + r_pend) < (OF_AW+1)'(OF_D));   // 发命令：计入在飞承诺
  //  ★§159 第 3 步：加「在飞命令数」上限，让背压真正生效
  //
  //    问题（第 2 步实测）：en=302,593 / rdvalid=300,000 都对，但 rd_cnt 只到 193,417（64.5%），
  //    差 106,583 拍；且 rb_cnt=0/rb_v=0/q_vld=0 ⇒ 数据没进下游 ⇒ 只能是被 of_data FIFO 吞掉。
  //
  //    机理：MIG UI 跑 300 MHz 返回，逻辑侧 100 MHz 消费（3:1 速率差）。
  //      r_of_room 只在**发命令前**检查 of_cnt，但 MIG 的读延迟 20~30 拍，
  //      这期间发出去多少条，之后必然回来多少拍 ⇒ 4 深/32 深都可能瞬间填满。
  //      原来 r_pend 没有上限（3 位可到 7），只要 app_rdy 就继续发 ⇒ FIFO 满时覆盖/溢出。
  //
  //    改法：限制最多 4 笔在飞（r_pend < 4）。这样最坏情况下 FIFO 里只积 4 拍，
  //      远小于 32 深 ⇒ 不会溢出；吞吐不受影响（MIG 的 app_rdy 本来就是主要背压源：
  //      实测 rdy/en ≈ 2.5 拍给一次授权）。
  //
  //    ★§159 第 4 步：4 -> 16。
  //      第 3 步实测证明 4 太紧：r_pend 恒为 4、of_ovf=0、rdvalid 与 scan_valid 差 1 拍
  //      ⇒ 数据没丢，纯粹是「4 笔在飞 / 20 拍延迟 = 20% 吞吐」把扫描钉在 52%。
  //      放到 16 后理论吞吐 80%；FIFO 最坏积压 16 拍 < OF_D=32，仍有余量。
  //  ★§159 第 7 步：发命令用 credit（计入在飞承诺），不用纯物理空间
  wire r_can_cmd = r_act && (r_todo != '0) && r_credit_ok && (r_pend < 5'd8);
  wire r_take_c  = r_can_cmd && app_rdy && !w_cmd_ph;

  assign app_cmd      = w_cmd_ph ? 3'd0 : 3'd1;
  assign app_addr     = w_cmd_ph ? UI_AW'(w_addr >> SA) : UI_AW'(r_addr >> SA);
  assign app_en       = w_cmd_ph || r_take_c;
  assign app_wdf_data = wr_data;
  assign app_wdf_mask = ~wr_strb;                     // 1 = 屏蔽
  assign app_wdf_wren = w_data_ph && wr_valid;
  assign app_wdf_end  = w_data_ph && wr_valid;        // 1 命令 = 1 字 ⇒ 恒为 end

  // ================================================================ 前端握手
  assign wr_ready = w_data_ph && wr_valid && app_wdf_rdy;   // 与 accept 条件一致
  // 读数据从输出 FIFO 出（app_rd_data 无反压 ⇒ 必须缓冲）
  assign rd_valid = (of_cnt != '0);
  assign rd_data  = of_data[of_rp];
  assign rd_last  = of_last[of_rp];
  wire   rd_out   = rd_valid && rd_ready;      // 前端取走一拍
  assign wr_ack   = wr_ack_q;
  assign rd_ack   = rd_ack_q;
  assign wr_commit= wr_cmt_q;

  // ================================================================ 主状态机
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      ws       <= W_ID;
      w_addr   <= '0;
      w_rem    <= '0;
      wr_ack_q <= 1'b0;
      wr_cmt_q <= 1'b0;
      // ★不变式 6：新增寄存器与 FIFO 数组全部复位（否则 X 污染）
      r_addr   <= '0;
      r_todo   <= '0;
      r_rem    <= '0;
      r_pend   <= '0;
      r_act    <= 1'b0;
      rd_ack_q <= 1'b0;
      of_wp    <= '0;
      of_rp    <= '0;
      of_cnt   <= '0;
      of_ovf_cnt <= 32'd0;
      for (int i = 0; i < OF_D; i++) begin
        of_data[i] <= '0;
        of_last[i] <= 1'b0;
      end
    end else begin
      wr_cmt_q <= 1'b0;

      // ---------------- 写机：ID → CMD → DATA
      case (ws)
        W_ID: begin
          if (wr_req && ready_ok) begin
            w_addr  <= wr_addr;
            w_rem   <= wr_beats;
            wr_ack_q<= 1'b1;
            ws      <= W_CMD;
          end else begin
            wr_ack_q <= 1'b0;
          end
        end

        W_CMD: begin
          wr_ack_q <= 1'b0;
          if (w_cmd_take) ws <= W_DATA;         // 命令只发一次
        end

        W_DATA: begin
          if (w_data_take) begin
            if (w_rem == 8'd0) begin
              wr_cmt_q <= 1'b1;
              ws       <= W_ID;
            end else begin
              w_rem  <= w_rem - 8'd1;
              w_addr <= w_addr + ADDR_W'(BEAT_B);
              ws     <= W_CMD;
            end
          end
        end
        default: ws <= W_ID;
      endcase

      // ---------------- 读机（多笔在飞；受理/命令/数据/输出四件事各管各的）
      // 受理：请求电平型，rd_ack 严格 1 拍脉冲
      if (!r_act) begin
        rd_ack_q <= 1'b0;
        if (rd_req && ready_ok) begin
          r_addr   <= rd_addr;
          r_todo   <= rd_beats + 1'b1;      // 命令数 = count
          r_rem    <= rd_beats;            // 待收拍数（0 ⇒ 下一拍是最后一拍）
          r_pend   <= '0;
          r_act    <= 1'b1;
          rd_ack_q <= 1'b1;
        end
      end else begin
        rd_ack_q <= 1'b0;
      end

      // 命令侧：连续发（地址自增）。app_addr 是组合的 r_addr，
      // 时序赋值 ⇒ app_en 有效那拍用的就是本条命令的地址 ✓
      if (r_take_c) begin
        r_addr <= r_addr + ADDR_W'(BEAT_B);
        r_todo <= r_todo - 1'b1;
      end

      // 数据侧：valid 一拍就必须接住（无反压）→ 入输出 FIFO
      // rd_last 沿用原语义：r_rem==0 时那一拍即本请求最后一拍
      // ★§110：加溢出保护 —— FIFO 满时**不再覆盖写**，改为计数上报。
      //   of_ovf_cnt 非 0 即说明 32 深仍不够（正常应为 0）。
      if (app_rd_data_valid) begin
        if (r_of_room) begin
          of_data[of_wp] <= app_rd_data;
          of_last[of_wp] <= (r_rem == '0);
          of_wp          <= of_wp + 1'b1;
        end else begin
          of_ovf_cnt     <= of_ovf_cnt + 32'd1;
        end
        if (r_rem != '0) r_rem <= r_rem - 1'b1;
      end

      // 在飞 / FIFO 计数：同拍既发又收 ⇒ 必须合并成一次赋值
      r_pend <= r_pend + (r_take_c ? 1'b1 : 1'b0)
                       - ((app_rd_data_valid && (r_pend != '0)) ? 1'b1 : 1'b0);
      of_cnt <= of_cnt
              + ((app_rd_data_valid && r_of_room) ? 1'b1 : 1'b0)
              - (rd_out ? 1'b1 : 1'b0);

      // 输出 FIFO 出队
      if (rd_out) of_rp <= of_rp + 1'b1;

      // 请求结束：命令发完 + 在飞归零 + FIFO 已空（数据全部交前端）
      if (r_act && (r_todo == '0) && (r_pend == '0) && (of_cnt == '0) &&
          !app_rd_data_valid && !rd_out)
        r_act <= 1'b0;
    end
  end

endmodule
