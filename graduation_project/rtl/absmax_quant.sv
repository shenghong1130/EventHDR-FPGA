// ============================================================================
// absmax_quant —— 全局 absmax 扫描 + int8 量化打包（接入 quant_core）
//
//   S_SCAN  : 第 1 遍读 scratch，求 M = max|V|（整域，非逐通道）
//   S_BROAD : 锁存 M；M = 0 → S_ZERO（全零快路径）
//   S_QUANT : 第 2 遍读，按"组"推进：每组 4 beats（4×8 = 32 个 int32 元素）
//             → 32 字节 int8；组内逐 beat 并行量化 8 元素攒入 out_word；
//             组满发 1 拍 256-bit 突发写（wr_req 保持到 wr_gnt）
//   S_DONE  : done 脉冲
//
//   尺寸对齐：elem 1,200,000 → beats 300,000 = 75,000 组 × 4；输出 2,400,000 B。
//   量化口径与 model/preprocess_ref.py::quantize_int8 逐位一致（见 quant_core）。
// ============================================================================
`include "efhi_preprocess_defs.svh"

module absmax_quant #(
  parameter int DATA_W         = 256,
  parameter int ELEMS_PER_BEAT = DATA_W / 32,     // 8 个 int32/beat
  parameter int GRP_BEATS      = 4                // 每组 beat 数（输出 1 个 256-bit beat）
)(
  input  logic        clk,
  input  logic        reset_n,

  input  logic        start,
  input  logic [63:0] scratch_base,
  input  logic [63:0] out_addr,
  input  logic [31:0] elem_count,        // 600*800*5 = 1,200,000
  input  logic        legacy_round,      // FLAGS[3]

  // ---------------- AXI 主口请求（由 axi_master_mux 转发）
  output logic        rd_req,
  output logic [63:0] rd_addr,
  output logic [31:0] rd_beats,
  input  logic [DATA_W-1:0] rd_data,
  input  logic        rd_valid,
  input  logic        rd_last,
  input  logic        rd_ack,          // ★ mux 已受理本笔请求（1 拍脉冲）

  output logic        wr_req,
  output logic [63:0] wr_addr,
  output logic [DATA_W-1:0] wr_data,
  output logic [DATA_W/8-1:0] wr_strb,
  input  logic        wr_gnt,
  input  logic        wr_done,

  // ---------------- 结果 / 状态
  output logic [31:0] absmax,
  output logic [31:0] out_bytes,
  output logic        busy,
  output logic        scan_done,      // 第 1 遍 absmax 扫描结束（单拍脉冲，仅供计时）
  output logic        done,
  output logic        clip_seen
);
  `include "efhi_arith_funcs.svh"

  localparam logic [2:0] S_IDLE  = 3'd0,
                        S_SCAN  = 3'd1,
                        S_BROAD = 3'd2,
                        S_QUANT = 3'd3,
                        S_ZERO  = 3'd4,
                        S_DONE  = 3'd5,
                        S_RECIP = 3'd6;      // 串行求 K = floor(2^38/M)（一窗一次，39 拍）

  logic [2:0]  state;
  logic [31:0] m_reg;
  // ---- 倒数串行除法：K = floor(2^38 / M)，39 拍算一次（一窗一次，代价可忽略）----
  //   被除数 2^38（首位 1，其余 0）⇒ 首位在第 1 拍移入
  //   quant_core 用 K 做"倒数乘法 + 余数校正"，对任意 M、V 都与精确除法逐位一致
  //   （声明必须在 m_reg 之后：rem_ge 引用 m_reg）
  logic [38:0] recip_r;                  // 商 K（≤ 2^38）
  logic [45:0] k127_r;                   // 127·K（折进常量，量化核只需 1 次乘法）
  logic [32:0] rem_r;                    // 余数（< M ≤ 2^32）
  logic [5:0]  rbit;                     // 位计数 1..39
  wire  [32:0] rem_sh = {rem_r[31:0], (rbit == 6'd1)};
  wire         rem_ge = (rem_sh >= {1'b0, m_reg});
  wire  [32:0] rem_nx = rem_ge ? (rem_sh - {1'b0, m_reg}) : rem_sh;
  wire  [38:0] quo_nx = {recip_r[37:0], rem_ge};
  logic [2:0]  qv_sr;                    // 量化结果有效（rb_v 打 3 拍，配 quant_core 的 3 拍流水）
  wire         q_vld = qv_sr[2];
  logic [31:0] rd_cnt;                   // 已读 beat（组内累计到 total_beats）
  logic [31:0] wr_cnt;                   // 已写输出 beat
  logic [31:0] total_beats;
  logic [2:0]  sub_beat;                 // 组内已攒 beat（0..GRP_BEATS-1）
  logic        rd_pending;
  logic [1:0]  rq_out;                       // 在读请求数（多未完成：最多 2 笔，配合 RB_D=64）
  logic        wr_pending;

  logic [DATA_W-1:0] out_word;           // 组内输出缓冲（32B）
  logic        req_hold;                 // 读请求未开始（电平；避免 mux 忙时脉冲丢失）
  // ★ WP0（2026-10-23）：受理应答后必须让请求电平**真正拉低至少 1 拍**，才允许发起下一笔。
  //   契约（mux 侧"电平去重"）：请求方以"电平拉低→再拉高"表示"新的一笔"。
  //   原实现的问题：S_QUANT 里"发起下一组读"与"收到 ack 撤请求"可能落在同一拍，
  //   后者被前者覆盖 ⇒ 电平始终为 1 ⇒ mux 认为还是同一笔 ⇒ **后续请求全部不被受理**
  //   ⇒ 量化遍停在 rd_cnt=299968/300000（实测，WP0 回归 A 档复现）。
  //   修法：req_wait_low 置位后，直到"观察到电平确实为低"才允许下一次请求。
  logic        req_wait_low = 1'b0;

  // ---- 读预取 FIFO（beat 级，8 深 = 256 B）------------------------------------
  //   动机（延迟注入实测）：原实现量化阶段每 4-beat 组暴露一次完整 DDR 读往返
  //   （scan 阶段 +77,344 拍/延迟拍，占总读敏感性 40%）。
  //   做法：请求"整组"发（FIFO 余量 ≥ GRP_BEATS 才发 AR → rd_valid 必被接收，不会丢拍）；
  //         数据入 FIFO，装配/量化从 FIFO 头取 → 读流与处理解耦，往返被并行隐藏。
  //   注：仅量化阶段使用；第 1 遍 absmax 扫描仍直连 rd_data（单次长 burst，本就不暴露）。
  localparam int RB_D   = 64;            // FIFO 深度（拍）
  localparam int RGRP   = 8;             // 每次读请求 = RGRP 个组
  localparam int RB_REQ = GRP_BEATS*RGRP;// 每次请求的拍数 = 32 拍 = 1 KB（< 4KB ✓）
  logic [DATA_W-1:0] rb_d  [0:RB_D-1];
  logic [6:0]        rb_cnt;             // 0..RB_D
  logic [5:0]        rb_wp, rb_rp;
  logic [DATA_W-1:0] rb_do;              // FIFO 头（寄存，供量化核组合使用，保持短路径）
  logic              rb_v;               // rb_do 有效（上一拍装好，本拍消费）
  // ★ 慢 B 实测（2026-10-21，B=200）：owner 队列满 → 写授权速率被压到 1/200 拍，
  //   而量化器每 4 拍就产一笔 ⇒ 无条件覆盖 wr_addr/wr_data ⇒ 丢 2/3 的写。
  //   修法：① 8 深后备 FIFO（不丢任何一笔）；② FIFO 占用 >=4 时**停止发起新读请求**
  //   （只限流，不冻结消费 ⇒ 不会错拍）；在飞 <=3 拍最多再凑满 1 组 ⇒ 不会溢出。
  localparam int WQ_D = 24;   // 必须 >= 读缓冲(64 拍)/GRP_BEATS(4) = 16，加 8 余量
  logic [63:0]       wq_a [0:WQ_D-1];
  logic [DATA_W-1:0] wq_d [0:WQ_D-1];
  logic [4:0]        wq_wp = 5'd0, wq_rp = 5'd0, wq_cnt = 5'd0;
  wire  wq_empty = (wq_cnt == 5'd0);
  wire  wq_hold  = (wq_cnt >= 5'd2);    // 限流读请求（留 18 余量 > 2 个在途读 64 拍 = 16 组）
  wire  wq_hold6 = (wq_cnt >= 5'd20);   // 冻结消费阈值（8 深留 2 余量吸收在飞拍）
  wire  grp_now  = q_vld && (sub_beat == 3'(GRP_BEATS-1));
  wire  wq_push  = grp_now && wr_pending && (wq_cnt < 5'd20);  // 到 20 才拒收（24 深留 4 余量）
  wire  wq_pop   = wr_gnt && !wq_empty;
  logic [31:0]       iss_cnt;
  // ??183????????? ?? ??????????????mux ???/???????
  //   ?????????? lost_flag??? rq_out ????????????
  logic [15:0]       rq_stall_cnt;
  logic              lost_flag;            // 已"发起"的 beat 数（地址推进用）

  assign rd_req = req_hold;

  // 并行 8 lane 量化（组合；m_reg 在 S_BROAD 锁存）
  logic signed [7:0] q_lane [0:ELEMS_PER_BEAT-1];
  logic              clip_lane [0:ELEMS_PER_BEAT-1];
  genvar gl;
  generate
    for (gl = 0; gl < ELEMS_PER_BEAT; gl++) begin : g_q
      quant_core u_q (
        .clk(clk),
        .reset_n(reset_n),
        .v(rb_do[gl*32 +: 32]),
        .m(m_reg),
        .legacy(legacy_round),
        .k127(k127_r),
        .q(q_lane[gl]),
        .clip_flag(clip_lane[gl])
      );
    end
  endgenerate

  wire [63:0] q_bytes = { q_lane[7], q_lane[6], q_lane[5], q_lane[4],
                          q_lane[3], q_lane[2], q_lane[1], q_lane[0] };

  // 扫描：宽读并行比较
  logic [31:0] scan_max;
  always_comb begin
    scan_max = 32'd0;
    for (int k = 0; k < ELEMS_PER_BEAT; k++) begin
      logic signed [31:0] vv;
      logic [31:0]        av;
      vv = rd_data[k*32 +: 32];
      av = vv[31] ? (32'd0 - vv) : vv;      // |V|
      if (av > scan_max) scan_max = av;
    end
  end

  assign total_beats = (elem_count + 32'(ELEMS_PER_BEAT) - 32'd1) / 32'(ELEMS_PER_BEAT);

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      state      <= S_IDLE;
      m_reg      <= 32'h0;
      rd_cnt     <= 32'h0;
      // ★§87：补复位（违反不变式 6 的历史遗漏）。
      //   原复位块只有 state/rd_cnt/rq_out/req_hold/…，**漏了 rb_cnt**，
      //   而它只在 S_IDLE/S_QUANT 运行时被清零（:214/:242）。
      //   AXI 模式下运行时会走到那两处 ⇒ X 被冲掉；
      //   native 模式下若跳过 ⇒ rb_cnt 恒 X ⇒ 读请求条件
      //   `(7'(RB_D) - rb_cnt) >= 7'(RB_REQ)` 恒假 ⇒ 扫描停在第 64 拍
      //   （实测 probeABS: rd_cnt=64/300000、rb_cnt=x、rq_out=0）。
      rb_cnt     <= 7'd0;
      rb_v       <= 1'b0;
      wr_cnt     <= 32'h0;
      sub_beat   <= 3'd0;
      rd_pending <= 1'b0;
      wr_pending <= 1'b0;
      wq_wp <= 5'd0; wq_rp <= 5'd0; wq_cnt <= 5'd0;
      out_word   <= {DATA_W{1'b0}};
      rq_out     <= 2'd0;
      req_hold   <= 1'b0;
      req_wait_low <= 1'b0;
      wr_req     <= 1'b0;
      busy       <= 1'b0;
      done       <= 1'b0;
      absmax     <= 32'h0;
      out_bytes  <= 32'h0;
      clip_seen  <= 1'b0;
      wr_data    <= {DATA_W{1'b0}};
      wr_strb    <= {DATA_W/8{1'b0}};
      // ★§109：补复位 `iss_cnt`（又一处违反不变式 6 的历史遗漏）
      //   它只在 S_ZERO(:247)/S_BROAD(:275) 这两个**状态切换**里清 0，
      //   复位分支漏了 ⇒ 上电后恒 X。
      //   而顶层把它的低 16 位拼进了调试寄存器：
      //     efhi_preprocess_top.sv:1491
      //       dbg4_state = {ifq_tmo_cnt, wr_fifo_cnt, ifq_cnt, iss_cnt[15:0]}
      //   ⇒ 读 0xA000_00BC 返回 0x0000xxxx。
      //   整板仿真里 PS VIP 的 AXI 协议检查器见到 RDATA 有 X 就
      //     ** Fatal: AXI4_ERRS_RDATA_X (axi_vip_axi4pc.sv:727)
      //   直接 $finish，业务跑不下去（实测 12055 ns 终止）。
      //   实测证据：[xprobe] RDADDR=0x0bc rdata=0000xxxx st_status=00000000
      //             （st_status 干净 ⇒ 与 ddr_ready_r / clear_done_r 无关）
      //   影响面：XCZU15EG 上板不会崩（RDATA 只是多一位随机值），但仿真必挂。
      iss_cnt    <= 32'h0;
    end else begin
      done   <= 1'b0;

      // 量化流水有效拍：rb_v 打 3 拍（quant_core 是 3 拍流水，输出比输入晚 3 拍）
      qv_sr <= {qv_sr[1:0], (state == S_QUANT) && rb_v};

      // ★ 收到受理应答立即撤请求（不必等第一拍数据）⇒ 消除重复受理窗口
      //   并置 req_wait_low：保证"电平真的拉低过 1 拍"后才允许发起下一笔（见上方契约说明）
      if (rd_ack) begin
        req_hold    <= 1'b0;
        req_wait_low <= 1'b1;
      end
      if (req_wait_low && !req_hold) req_wait_low <= 1'b0;   // 已观察到低电平 ⇒ 重新武装

      case (state)
        // ------------------------------------------------ 第 1 遍：absmax 扫描
        S_IDLE: if (start) begin
          state    <= S_SCAN;
          busy     <= 1'b1;
          // ★§106：**跨窗复位**（不变式 6 的跨窗延伸）
          //   原实现只清 m_reg/rd_cnt/wr_cnt，组内与队列状态全部带过窗，
          //   导致双窗时窗 1 的 event_int8 出现 4 字节 "got=00"（整拍丢失）：
          //     · sub_beat 残留 ⇒ 组边界错位 ⇒ 某组只攒了 3 拍就 push
          //     · wq_cnt  残留 ⇒ wq_push 的容量判断 (wq_cnt<20) 提前为假 ⇒ 组被拒收
          //   这些在上电复位（:185）里有，但 start 时没有 —— 单窗发现不了。
          m_reg      <= 32'h0;
          rd_cnt     <= 32'h0;
          wr_cnt     <= 32'h0;
          sub_beat   <= 3'd0;
          rb_cnt     <= 7'd0;
          rb_v       <= 1'b0;
          rd_pending   <= 1'b0;
        rq_stall_cnt <= 16'd0;
        lost_flag    <= 1'b0;
          wr_pending <= 1'b0;
          wq_wp      <= 5'd0;
          wq_rp      <= 5'd0;
          wq_cnt     <= 5'd0;
          out_word   <= {DATA_W{1'b0}};
          rq_out     <= 2'd0;
          req_wait_low <= 1'b0;
          absmax     <= 32'h0;
          out_bytes  <= 32'h0;
          clip_seen  <= 1'b0;
          rd_addr  <= scratch_base;
          rd_beats <= total_beats;
          req_hold <= 1'b1;
          rb_cnt   <= 4'd0;                    // 预取 FIFO 清空
          rb_wp    <= 3'd0;
          rb_rp    <= 3'd0;
          rb_v     <= 1'b0;
          iss_cnt  <= 32'h0;
        end

        S_SCAN: begin
          if (rd_valid) begin
            req_hold <= 1'b0;                     // 请求已开始
            if (scan_max > m_reg) m_reg <= scan_max;
            rd_cnt <= rd_cnt + 32'd1;
            // ★ RDLAST_GATE（2026-10-22）：rd_last 只在"本遍已收满 total_beats"时才认。
            //   若 mux 因上下文重载提前给出 last，这里不退遍 ⇒ 剩余拍在扫描遍内被吃掉，
            //   不会跨过 S_BROAD 漏进量化遍（板上表现为 event 输出前移 512B）。
            if (rd_last && ((rd_cnt + 32'd1) >= total_beats)) state <= S_BROAD;
          end
        end

        // ------------------------------------------------ 锁存 M，分流
        S_BROAD: begin
          absmax     <= m_reg;
          rd_cnt     <= 32'h0;
          sub_beat   <= 3'd0;
          rd_pending <= 1'b0;
          wr_pending <= 1'b0;
          out_word   <= {DATA_W{1'b0}};
          rq_out     <= 2'd0;
          rb_cnt     <= 4'd0;                  // 预取 FIFO 清空
          rb_wp      <= 3'd0;
          rb_rp      <= 3'd0;
          rb_v       <= 1'b0;
          iss_cnt    <= 32'h0;
          rem_r   <= 33'd0;                     // 初始化倒数串行除法
          recip_r <= 39'd0;
          k127_r  <= 46'd0;
          rbit    <= 6'd1;
          qv_sr   <= 3'd0;
          if (m_reg == 32'h0) state <= S_ZERO;
          else                state <= S_RECIP;  // 先串行算出倒数 K，再进量化
        end

        // ---------------------------------------- S_RECIP：串行恢复余数除法 K = floor(2^38 / M)
        //   被除数 2^38（首位 1，其余 0）→ 39 拍；每拍 1 级 33 位比较+减法（逻辑级数 ~10）
        //   quant_core 用它做倒数乘法，再做一次余数校正 ⇒ 结果与精确除法逐位一致
        S_RECIP: begin
          if (rbit == 6'd40) begin
            state <= S_QUANT;
          end else begin
            rem_r   <= rem_nx;
            recip_r <= quo_nx;
            k127_r  <= 46'(quo_nx) * 46'd127;   // 127·K 与 K 同步寄存（量化核只需 1 次乘法）
            rbit    <= rbit + 6'd1;
          end
        end

        // ------------------------------------------------ 第 2 遍：量化打包
        S_QUANT: begin
          // 收尾：全部 beat 已到达、FIFO/头寄存器/装配/写机都排空（避免悬空读请求 → mux 空转）
          if ((rd_cnt >= total_beats) && !rd_pending && (rq_out == 2'd0) && (rb_cnt == 4'd0) && !rb_v && !q_vld
              && (sub_beat == 3'd0) && !wr_pending && wq_empty) begin
            state <= S_DONE;
          end
          // 发起下一组读：只要"整组能进 FIFO"（**不再等上一组写完成** → 读往返被并行隐藏）
          // ★★§188 第 2 半（关键）：必须等**请求电平已经回落**（`!req_hold`）才能发下一笔。
          //
          //   缺陷（tb_abs_reqhold +ACK_LAT=2 逐拍实测）：
          //     t=1185000  issue q1 → req_hold=1（rq_out=1, iss=32）
          //     t=1215000  mux 只为"这根电平"ack 一次
          //     t=1225000  req_hold 回落，但 rq_out=2／iss=64 ⇒ **q2 早已在 ack 之前
          //                搭在同一根电平上发出**（电平本来就已经是 1，没有新的上升沿）
          //   ⇒ mux 的电平去重（scan_req_seen）看见"一笔"就 ack 一次，q2 那笔永久丢失。
          //   ⇒ 终态：iss_cnt=total、rd_cnt=total-32、rq_out=1、
          //           mux rd_st=R_IDLE + ifq_empty=1（与上板 0x00006140/0x93E0 一致）。
          //
          //   真机触发窗口 = mux 忙（rd_st=R_AR 等桥 ack，或 ifq_cnt>=4）时电平已高、
          //   尚未 ack 的那几拍。`req_wait_low` 只挡"ack 之后"的重复受理，挡不住这个。
          //   加上 `!req_hold` 后：一笔 = 一个完整上升沿，契约才真正成立。
          //   代价：下一笔最早在"上一笔被 ack（电平回落）"后 1 拍发出，吞吐无损。
          else if ((rq_out < 2'd2) && (iss_cnt < total_beats) && !wq_hold
                   && !req_wait_low && !rd_ack           // ★ 契约：电平必须先拉低过（见 req_wait_low 说明）
                   && !req_hold                          // ★★§188：电平已回落 ⇒ 新的上升沿才是新的一笔
                   && ((7'(RB_D) - rb_cnt) >= 7'(RB_REQ))) begin
            req_hold   <= 1'b1;
            rd_addr    <= scratch_base + 64'(iss_cnt) * 64'(DATA_W/8);
            rd_beats   <= 32'(RB_REQ);
            iss_cnt    <= iss_cnt + 32'(RB_REQ);
            rd_pending <= 1'b1;
            rq_out     <= rq_out + 2'd1;            // 多未完成：允许 2 笔请求同时在飞
          end

          // 入队：整组余量在发 AR 前已保证 → rd_valid 必可接收
          // ★★§188（2026-11-03 上板定罪）：**请求电平只能由 rd_ack 撤销，不能由 rd_valid 撤销**
          //
          //   原实现这里有一句 `req_hold <= 1'b0;`（注释"请求已开始"），与上方
          //   `if (rd_ack) req_hold <= 0` 重复，但**多了一个致命语义**：它把
          //   "上一笔的数据回来了"误当成"这一笔已经被受理"。
          //
          //   两种必死路径（都是本 bug 的直接成因）：
          //     (a) 同一拍：`else if` 刚把 req_hold 置 1，本句在同一 always 块里
          //         随后覆盖为 0 ⇒ 电平**一拍都没出现**，mux 的
          //         `scan_acc_hit(scan_rd_req && !scan_req_seen)` 永不成立，
          //         而 rq_out 已 +1、iss_cnt 已推进 ⇒ 该 32 拍永久丢失。
          //     (b) 下一拍：req_hold 已为 1 但 mux 此刻忙（rd_st=R_AR 等桥 ack /
          //         ifq_cnt>=4），此时恰好有上一笔的 rd_valid ⇒ 电平被提前撤掉
          //         ⇒ mux 同样没受理 ⇒ 同样永久丢失。
          //   两者都只影响"一笔"，因为后续请求照常发得出去（rq_out 里那笔永远挂着）：
          //     ⇒ 终态 iss_cnt=total_beats、rd_cnt=total_beats-32、rq_out=1、
          //        mux 侧 rd_st=R_IDLE + ifq_empty=1 + ifq_cnt=0（上板实测 0x00006140/0x000093E0）。
          //
          //   电平握手契约（mux 侧 `scan_req_seen` 电平去重）要求：请求方**保持到 ack**。
          //   本句是唯一违反该契约的地方（S_SCAN 的那句是冗余但安全的：单笔长 burst，
          //   数据不可能早于 ack 到达）。
          if (rd_valid) begin
            rb_d[rb_wp] <= rd_data;
            rb_wp       <= rb_wp + 3'd1;
            rd_cnt      <= rd_cnt + 32'd1;
            // 本请求 beat 全部到齐 → 释放"在飞"标志，允许发下一个请求
            if (((rd_cnt + 32'd1) % 32'(RB_REQ)) == 32'd0) begin
              rd_pending <= 1'b0;
              // ★ 饱和扣减：真机可能多到几拍（实测多 64 拍）；2 位 rq_out 一旦回绕成 2
              //   就会让量化器"以为还有 2 笔在飞" ⇒ 永不收尾（板上卡 T_SCANQUANT）。
              if (rq_out != 2'd0) rq_out <= rq_out - 2'd1;
            end
          end

          // 出队到寄存器（供下一拍消费）；计数单点更新，避免多驱动
          wq_cnt <= wq_cnt + (wq_push ? 5'd1 : 5'd0) - (wq_pop ? 5'd1 : 5'd0);
          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - ((rb_cnt != 4'd0) ? 4'd1 : 4'd0);
          if (rb_cnt != 4'd0) begin
            rb_do <= rb_d[rb_rp];
            rb_rp <= rb_rp + 3'd1;
            rb_v  <= 1'b1;
          end else begin
            rb_v  <= 1'b0;
          end

          // 消费一个 beat：量化（1 拍流水）→ 组装配 → 组满发 256-bit 写
          if (q_vld) begin
            out_word[sub_beat*64 +: 64] <= q_bytes;
            for (int k = 0; k < ELEMS_PER_BEAT; k++)
              if (clip_lane[k]) clip_seen <= 1'b1;

            if (sub_beat == 3'(GRP_BEATS-1)) begin
              // 组满：发 1 个 256-bit 写（数据 = 先前攒的 24B + 本拍 8B）
              if (!wr_pending) begin                  // cur 空闲 → 直通（与旧实现同拍）
                wr_req     <= 1'b1;
                wr_addr    <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
                wr_data    <= { q_bytes, out_word[DATA_W-65:0] };
                wr_strb    <= {(DATA_W/8){1'b1}};
                wr_pending <= 1'b1;
              end else if (wq_push) begin             // cur 忙 → 入 FIFO，**不覆盖**
                wq_a[wq_wp] <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
                wq_d[wq_wp] <= { q_bytes, out_word[DATA_W-65:0] };
                wq_wp       <= (wq_wp + 5'd1) % 5'(WQ_D);
              end
              sub_beat   <= 3'd0;
              wr_cnt     <= wr_cnt + 32'd1;
            end else begin
              sub_beat <= sub_beat + 3'd1;
            end
          end

          if (wr_gnt) begin
            if (!wq_empty) begin
              wr_req     <= 1'b1;
              wr_addr    <= wq_a[wq_rp];
              wr_data    <= wq_d[wq_rp];
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              wq_rp      <= (wq_rp + 5'd1) % 5'(WQ_D);
            end else begin
              wr_req     <= 1'b0;
              wr_pending <= 1'b0;
            end
          end
        end

        // ------------------------------------------------ M = 0 快路径（全零输出）
        S_ZERO: begin
          if (!wr_pending) begin
            wr_req     <= 1'b1;
            wr_addr    <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
            wr_data    <= {DATA_W{1'b0}};
            wr_strb    <= {(DATA_W/8){1'b1}};
            wr_pending <= 1'b1;
            wr_cnt     <= wr_cnt + 32'd1;
          end
          if (wr_gnt) begin
            if (!wq_empty) begin
              wr_req     <= 1'b1;
              wr_addr    <= wq_a[wq_rp];
              wr_data    <= wq_d[wq_rp];
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              wq_rp      <= (wq_rp + 5'd1) % 5'(WQ_D);
            end else begin
              wr_req     <= 1'b0;
              wr_pending <= 1'b0;
            end
          end
          if (wr_cnt >= (total_beats / 32'(GRP_BEATS))) state <= S_DONE;
        end

        // ------------------------------------------------ 收尾
        S_DONE: begin
          busy      <= 1'b0;
          done      <= 1'b1;
          out_bytes <= elem_count;
          //  ★★§160（2026-10-31）：收尾必须清写请求，否则 wr_req 永久为 1
          //
          //    缺陷：S_QUANT/S_ZERO 里 `wr_req <= 1'b1`（L402/L411）之后，
          //    若同拍满足 `wr_cnt >= target`（L422）而切到 S_DONE，
          //    本状态原先**没有清 wr_req** ⇒ 它保持 1 直到下一次 start。
          //    后果：top 的 `quant_done = quant_done_q & !abs_wr_req`（L1451）
          //    被永久挡住 ⇒ STATUS 永不置 QUANT_DONE(bit5) ⇒ tstate 死在 T_SCANQUANT。
          //    实测证据（整板 TB，1/10 规模）：done_p=1 / done_q=1 / abs_wr_req=1
          //    且 abs.state 已回 0、wr_cnt 已到顶 7,500。
          wr_req    <= 1'b0;
          wr_pending<= 1'b0;
          state     <= S_IDLE;
        end
        default: state <= S_IDLE;
      endcase
    end
  end

  // TODO(rtl): 宽位宽并行（多 quant lane/多 bank 交织）与多未完成读（吞吐优化，见 docs/高吞吐微架构.md）
  // 计时用：扫描结束脉冲
  assign scan_done = (state == S_SCAN) && rd_valid && rd_last &&
                     ((rd_cnt + 32'd1) >= total_beats);

endmodule
