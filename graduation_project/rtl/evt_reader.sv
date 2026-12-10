// ============================================================================
// evt_reader —— 事件记录顺序读 + 解析 + 窗口过滤 + ROI 裁剪 + 单调性防呆
//
//   输入：EVT_ADDR（64bit 起始字节地址，PS 写时对齐得到）+ REC_COUNT（记录数）
//   读取：宽突发（256 bit = 2 条 16B 记录/beat），首尾按 beat 对齐多读，
//         多读部分由时间戳过滤丢弃（"多读无害、漏读有害"）
//   记录布局（小端）：x@0 u16, y@2 u16, p@4 u8, pad@5-7, t@8 u64
//
//   吞吐模型（M1 功能基线）：
//     每收 1 个 beat（2 条记录）锁入缓冲，随后用 2 拍逐条输出（每拍 1 条事件）。
//     因此对外给出 rd_ready 背压（缓冲空时才能收）——axi_master_mux 据此控制 rready。
//     （更高吞吐的"双路输出/每拍 2 条"属后续优化，数值语义不变。）
// ============================================================================
`include "efhi_preprocess_defs.svh"

module evt_reader #(
  parameter int  DATA_W = 256,           // AXI 读数据宽度（bit）
  parameter int  RECS_PER_BEAT = DATA_W / (8*16)
)(
  input  logic        clk,
  input  logic        reset_n,

  // ---------------- 控制
  input  logic        start,
  input  logic [63:0] evt_addr,
  input  logic [31:0] rec_count,
  input  logic [63:0] window_end,      // t0
  input  logic [31:0] window_us,         // T
  // （v2 删除 SKEW_US：时间戳严格有序，未实现 ✗）
  input  logic [15:0] roi_x0,
  input  logic [15:0] roi_y0,
  input  logic [15:0] out_w,
  input  logic [15:0] out_h,

  // ---------------- AXI 主口（读请求；由 axi_master_mux 转发）
  output logic        rd_req,
  input  logic        rd_ack,        // ★WP2：主口受理应答（1 拍脉冲）—— 请求保持电平直到它
  output logic [63:0] rd_addr,
  output logic [31:0] rd_beats,
  input  logic [DATA_W-1:0] rd_data,
  input  logic        rd_valid,
  input  logic        rd_last,
  output logic        rd_ready,          // 可接收下一个 beat（背压 → mux 的 rready）

  // ---------------- 事件流输出
  output logic        ev_valid,
  input  logic        ev_ready,          // 下游可接收（目标引擎空闲）——背压握手
  output logic [15:0] ev_x,              // ROI 归一化后坐标（已减 x0/y0）
  output logic [15:0] ev_y,
  output logic        ev_p,              // 1 = 正
  output logic [63:0] ev_t,
  output logic [2:0]  ev_bin_hint,       // 未使用（权重由 q12_weight 计算）

  // ---------------- 统计 / 错误
  output logic [31:0] accepted,
  output logic [31:0] dropped,           // 总丢弃 = 时间窗外 + ROI 外 + beat 余量
  output logic [31:0] drop_roi,          // 其中：窗内但 ROI 坐标越界（dropped 的子集）
  // ---- 热点像素剔除（方案 A）：ROI 归一化坐标比较，默认关闭 ----
  input  logic        hot_en,
  input  logic [31:0] hot_xy0, hot_xy1, hot_xy2, hot_xy3,
  output logic [31:0] hot_drop,
  output logic        order_err,         // 时间戳下降 → ERROR_CODE=4
  output logic        bus_ovf,           // 读取字节数/记录数不一致
  output logic        done,              // 本窗扫描完成（1 拍脉冲）

  // ---------------- 上板定位调试输出（§168，只读，不参与数据通路）----------------
  //   用途：定位上板 ACCEPTED=0（窗口边界算错？首条时间戳超窗？ROI 越界？）
  //   语义见 docs/接口与寄存器定义.md 的 0x0D0~0x0F0 一节
  output logic [63:0] dbg_t0,            // 窗口下界（含 WIN_CENTER 修正后的 t0q）
  output logic [63:0] dbg_t1,            // 窗口上界 t1q
  output logic [31:0] dbg_first_t,       // 首条记录时间戳 cur_t
  output logic [31:0] dbg_first_xy,      // 首条记录 {y[15:0], x[15:0]}（原始坐标，未减 ROI）
  output logic [7:0]  dbg_flags          // {seen, order_err, hot_hit, accept, in_roi, in_win, beat_buf_v, rsvd}
);

  // v2 窗定位开关：**默认关闭**（先保证功能正确 ✓）
  //   · 关闭（默认）：从 EVT_ADDR 顺流读到帧尾，靠时间戳过滤 ⇒ 功能正确、但耗时 ∝ 全帧 ✗（≈106 ms）
  //   · 开启（+define+EVT_SEEK）：两段二分定位 + 精确突发 ⇒ 耗时 ∝ 窗内 ✓（≈16 ms）
  //   待"探测读 × mux 耦合"查清后再把默认打开 ✓（见 docs/真实数据吞吐与4K_resize方案.md §2.7）
`ifdef EVT_SEEK
  localparam bit SEEK_EN = 1'b1;
`else
  localparam bit SEEK_EN = 1'b0;
`endif

  localparam logic [3:0] S_IDLE   = 4'd0,
                        S_ISSUE  = 4'd1,
                        S_STREAM = 4'd2,
                        S_DONE   = 4'd3,
                        // v2 窗定位（二分）：PS 只给**全帧**基址与条数 ⇒ IP 自己找窗起点 ✓
                        S_SK_REQ = 4'd4,     // 发一次探测读（1 beat = 2 条）
                        S_SK_RD  = 4'd5,     // 收探测 beat → 比较 ts 与 t0 → 收敛或继续
                        S_SK_GO  = 4'd6;     // 从定位起点发顺流读

  logic [3:0]  state, state_next;
  // ---- v2 seek：记录索引的二分（不变量：答案 ∈ [sk_lo, sk_hi]，收敛到
  //      首个 ts ≥ t0 的记录号；sk_lo == sk_hi == REC_COUNT 表示"窗在数据之后" ✓）
  logic [31:0] sk_lo, sk_hi;
  logic [31:0] st_start;                 // 顺流起点记录号（首个 ts ≥ t0 ✓）
  logic [31:0] st_end;                   // 顺流终点记录号（首个 ts ≥ t1 ✓）
  logic        sk_phase;                 // 0 = 找 start（界 t0）；1 = 找 end（界 t1）✓
  logic [63:0] rd_ptr;                   // 当前读地址（beat 对齐，预留）
  logic [31:0] beats_left;
  logic [31:0] beat_cnt;                 // 实际收到的 beat 数（收尾一致性校验用）
  logic [63:0] t_prev;
  logic [63:0] t0, t1;

  // beat 缓冲与逐条输出
  logic [DATA_W-1:0] beat_buf;
  logic              beat_buf_v;
  logic              last_pending;       // 本 beat 为整批最后一个
  logic              out_phase;          // 0 = 输出第 1 条记录，1 = 输出第 2 条
  logic              stream_done;        // 最后一条输出完毕（1 拍）

  // ---- ① 每窗常量预寄存 -------------------------------------------------------
  //   这些值在窗口内恒定，却原来每个 beat 都重算（64 位加法 + 2 个 16 位加法 ✗）→
  //   全压在关键路径上。改为 start 时算一次并寄存，比较器直接用寄存值。
  logic [63:0] t0q, t1q;
  logic [15:0] roi_x0q, roi_x1q, roi_y0q, roi_y1q;
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      t0q <= 64'h0;     t1q <= 64'h0;
      roi_x0q <= 16'h0; roi_x1q <= 16'h0;
      roi_y0q <= 16'h0; roi_y1q <= 16'h0;
    end else if (start) begin
      // v2 语义：PS 给不出 t0 ⇒ 寄存器承载窗**终点** t_end（= aps_ts_end）✓
      //   窗 = [t_end − T, t_end)  ⇒ t0 由 IP 自己算（一次 64 位减法 ✓），t1 = t_end ✓
      t0q     <= window_end - 64'(window_us);
      t1q     <= window_end;
      roi_x0q <= roi_x0;
      roi_x1q <= roi_x0 + out_w;
      roi_y0q <= roi_y0;
      roi_y1q <= roi_y0 + out_h;
    end
  end

  assign t0 = t0q;
  assign t1 = t1q;

  // 起点按 beat 对齐向下取整
  wire [63:0] rd_start = {evt_addr[63:7], 7'b0};                 // 128B 对齐

  // ---- v2 seek 的地址/长度/比较 -------------------------------------------------
  wire [31:0] sk_mid   = 32'((sk_lo + sk_hi) >> 1);              // 本次探测的记录号
  wire [63:0] sk_addr  = rd_start + 64'(sk_mid >> 1) * 64'd32;   // 该记录所在 beat（32B ✓）
  // 探测 beat 里的目标记录（lane = mid&1 ✓）：**直接用本次到达的 rd_data**（用寄存器会差一次探测 ✗）
  wire [127:0] sk_rec  = sk_mid[0] ? rd_data[255:128] : rd_data[127:0];
  wire [63:0]  sk_t    = sk_rec[95:64];                          // 记录布局：t@8 u64 ✓
  wire [63:0]  sk_bound = sk_phase ? t1q : t0q;                  // 第二段以 t1 为界（找 end ✓）
  wire         sk_lt   = (sk_t < sk_bound);                      // ts < 界 ⇒ 答案在其后
  wire [31:0] sk_lo_n  = sk_lt ? 32'(sk_mid + 32'd1) : sk_lo;
  wire [31:0] sk_hi_n  = sk_lt ? sk_hi               : sk_mid;
  // 顺流长度 = 窗内记录数（按**向下对齐到 beat 的起点**算 ✓）
  //   ⚠ 起点被对齐到 (start>>1)*32 ⇒ 若 start 为奇数，第一个 beat 只用一半
  //      ⇒ 必须用 (end − (start&~1)) 计数，否则会少读一个 beat（丢末尾记录 ✗）
  wire [31:0] st_algn  = st_start & ~32'd1;
  wire [31:0] st_recs  = 32'(st_end - st_algn);
  wire [31:0] st_beats = 32'((st_recs + RECS_PER_BEAT - 1) / RECS_PER_BEAT);

  // 背压：只有缓冲空时才能接收新 beat；seek 阶段也要能收探测 beat ✓
  assign rd_ready = ((state == S_STREAM) && !beat_buf_v) || (state == S_SK_RD);

  // ---------------------------------------------------------------- 当前输出记录（组合）
  wire [127:0] cur_rec = out_phase ? beat_buf[255:128] : beat_buf[127:0];
  wire [15:0]  cur_x   = cur_rec[15:0];
  wire [15:0]  cur_y   = cur_rec[31:16];
  wire         cur_p   = cur_rec[32];
  wire [63:0]  cur_t   = cur_rec[95:64];

  wire in_win  = (cur_t >= t0q) && (cur_t < t1q);
  wire in_roi  = (cur_x >= roi_x0q) && (cur_x < roi_x1q) &&
                 (cur_y >= roi_y0q) && (cur_y < roi_y1q);
  // ★ 热点剔除：只在 ROI 内比较，纯旁路（hot_en=0 时与改前完全等价）
  wire [31:0] cand_xy = {cur_y - roi_y0q, cur_x - roi_x0q};
  wire hot_hit = hot_en && ((cand_xy == hot_xy0) || (cand_xy == hot_xy1) ||
                            (cand_xy == hot_xy2) || (cand_xy == hot_xy3));
  wire accept  = beat_buf_v && in_win && in_roi && !hot_hit;

  assign ev_valid = accept;
  assign ev_x     = cur_x - roi_x0q;
  assign ev_y     = cur_y - roi_y0q;
  assign ev_p     = cur_p;
  assign ev_t     = cur_t;
  assign ev_bin_hint = 3'd0;

  // ---------------------------------------------------------------- §168 调试观测
  //   首条记录（本窗第一个有效 beat 的第 0 条）的时间戳/坐标一次性锁存，
  //   上板只要 mrd 一次就能判断"窗口边界错"还是"ROI 越界"还是"根本没读到"。
  //   纯观测：不参与任何数据通路，复位清零、start 重新武装。
  logic dbg_seen;
  logic ord_dbg_done;      // ★§168：单调性下降只打印一次
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      dbg_seen     <= 1'b0;
      dbg_first_t  <= 32'h0;
      dbg_first_xy <= 32'h0;
      ord_dbg_done <= 1'b0;
    end else if (start) begin
      dbg_seen     <= 1'b0;
      ord_dbg_done <= 1'b0;
    end else if (!dbg_seen && beat_buf_v) begin
      dbg_seen     <= 1'b1;
      dbg_first_t  <= cur_t[31:0];
      dbg_first_xy <= {cur_y, cur_x};
    end
  end

  assign dbg_t0    = t0q;
  assign dbg_t1    = t1q;
  assign dbg_flags = {dbg_seen, order_err, hot_hit, accept, in_roi, in_win,
                      beat_buf_v, 1'b0};

  // ---------------------------------------------------------------- 状态转移
  always_comb begin
    state_next = state;
    case (state)
      S_IDLE:   if (start) state_next = (rec_count == 0) ? S_ISSUE :
                                        (SEEK_EN ? S_SK_REQ : S_SK_GO);
      // 注意：beats_left 在本拍才由 NBA 加载，判断必须用组合的 st_beats，否则立即误跳 S_DONE
      // ★WP2：S_ISSUE 必须等主口**受理应答**（rd_ack）才进 S_STREAM：
      //   rd_req 改为电平保持到 ack（脉冲在主口忙时会被丢 ⇒ 双方互等死锁，
      //   实测：EV 段长加大后事件流卡在 beat_cnt=3040）。
      S_ISSUE:  state_next = (st_beats == 0) ? S_DONE : (rd_ack ? S_STREAM : S_ISSUE);
      S_SK_REQ: state_next = rd_ack ? S_SK_RD : S_SK_REQ;   // ★WP2：同样等 ack
      // phase0 收敛后不结束，而是重设区间继续搜 end（⇒ 仍是 S_SK_REQ ✓）
      S_SK_RD:  if (rd_valid)
                  state_next = ((sk_lo_n >= sk_hi_n) && sk_phase) ? S_SK_GO : S_SK_REQ;
      S_SK_GO:  state_next = S_ISSUE;
      S_STREAM: if (stream_done) state_next = S_DONE;    // 最后一条记录输出完毕
      S_DONE:   state_next = S_IDLE;
      default:  state_next = S_IDLE;
    endcase
  end

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      state        <= S_IDLE;
      rd_req       <= 1'b0;
      rd_addr      <= 64'h0;
      rd_beats     <= 16'd0;
      rd_ptr       <= 64'h0;
      beats_left   <= 32'h0;
      beat_cnt     <= 32'h0;
      accepted     <= 32'h0;
      dropped      <= 32'h0;
      drop_roi     <= 32'h0;
      hot_drop     <= 32'h0;
      order_err    <= 1'b0;
      bus_ovf      <= 1'b0;
      t_prev       <= 64'h0;
      beat_buf     <= {DATA_W{1'b0}};
      beat_buf_v   <= 1'b0;
      last_pending <= 1'b0;
      out_phase    <= 1'b0;
      stream_done  <= 1'b0;
      done         <= 1'b0;
      sk_lo        <= 32'h0;
      sk_hi        <= 32'h0;
      st_start     <= 32'h0;
    end else begin
      state       <= state_next;
      rd_req      <= 1'b0;
      stream_done <= 1'b0;
      done        <= 1'b0;

      case (state)
        S_IDLE: begin
          // 仅在启动时清零：计数与错误标志保持到下一窗，供 PS 回读（不静默清除）
          if (start) begin
            sk_lo      <= 32'h0;                   // v2 seek：二分区间 [0, REC_COUNT] ✓
            sk_hi      <= rec_count;
            sk_phase   <= 1'b0;                    // 先找 start（界 t0 ✓）
            st_start   <= 32'h0;                   // seek 关闭时即为"整帧顺流"✓（start=0）
            st_end     <= rec_count;               //   （end=REC_COUNT ✓ 靠时间过滤丢弃窗外 ✓）
            accepted   <= 32'h0;
            dropped    <= 32'h0;
            drop_roi   <= 32'h0;
            hot_drop   <= 32'h0;
            beat_cnt   <= 32'h0;
            order_err  <= 1'b0;
            bus_ovf    <= 1'b0;
            t_prev     <= 64'h0;
            beat_buf_v <= 1'b0;
          end
        end

        S_ISSUE: begin
          rd_addr    <= rd_start + 64'(st_start >> 1) * 64'd32;   // 从定位起点（beat 对齐 ✓）
          rd_beats   <= st_beats;
          beats_left <= st_beats;
          // ★WP2：请求保持为电平，直到主口受理（rd_ack）⇒ 脉冲不会被丢
          if (rd_ack) rd_req <= 1'b0;
          else        rd_req <= 1'b1;
        end

        // ---------------- v2 窗定位：二分探测（每次 1 beat = 2 条记录）--------------
        S_SK_REQ: begin
          rd_addr  <= sk_addr;
          rd_beats <= 32'd1;
          // ★WP2：同样保持电平直到受理
          if (rd_ack) rd_req <= 1'b0;
          else        rd_req <= 1'b1;
        end

        S_SK_RD: begin
          if (rd_valid) begin
            sk_lo <= sk_lo_n;
            sk_hi <= sk_hi_n;
            if (sk_lo_n >= sk_hi_n) begin
              if (!sk_phase) begin
                st_start <= sk_lo_n;             // ✓ start 定（首个 ts ≥ t0）
                sk_lo    <= sk_lo_n;             // 第二段区间 = [start, REC_COUNT] ✓
                sk_hi    <= rec_count;
                sk_phase <= 1'b1;
              end else begin
                st_end   <= sk_lo_n;             // ✓ end 定（首个 ts ≥ t1）
              end
            end
          end
        end

        S_SK_GO: begin
          out_phase <= st_start[0];              // 起点记录在 beat 内的 lane ✓
          beat_cnt  <= 32'h0;
        end

        S_STREAM: begin
          if (!beat_buf_v) begin
            // 接收一个 beat（2 条记录）入缓冲
            if (rd_valid) begin
              beat_buf     <= rd_data;
              beat_buf_v   <= 1'b1;
              last_pending <= rd_last;
              out_phase    <= 1'b0;
              beat_cnt     <= beat_cnt + 32'd1;
            end
          end else begin
            // 逐条输出（每拍 1 条）：过滤 + ROI + 统计；下游就绪（ev_ready）才推进
            if (ev_ready) begin
              if (accept) begin
                accepted <= accepted + 32'd1;
                if (cur_t < t_prev) begin
                  order_err <= 1'b1;                     // 单调性防呆
                  // ★§168 定位：只打第一次，避免刷屏（上板诊断也靠寄存器 0x230[5]）
                  if (!ord_dbg_done) begin
                    ord_dbg_done <= 1'b1;
                    $display("[order] DECREASE beat_cnt=%0d cur_t=%0d t_prev=%0d x=%0d y=%0d p=%0d",
                             beat_cnt, cur_t, t_prev, cur_x, cur_y, cur_p);
                  end
                end
                t_prev   <= cur_t;
              end else if (in_win && in_roi) begin
                dropped  <= dropped + 32'd1;              // 窗内/ROI 内但命中热点
                hot_drop <= hot_drop + 32'd1;
              end else if (in_win) begin
                dropped  <= dropped + 32'd1;              // 窗内但 ROI 外
                drop_roi <= drop_roi + 32'd1;
              end else begin
                dropped  <= dropped + 32'd1;              // 时间窗外（含 beat 余量与 skew 段）
              end

              if (out_phase) begin
                beat_buf_v  <= 1'b0;
                stream_done <= last_pending;              // 最后一条输出完 → 结束
              end else begin
                out_phase   <= 1'b1;
              end
            end
          end
        end

        S_DONE: begin
          // 收尾一致性校验：① 收到的 beat 数应为 total_beats（否则漏读/截断）；
          //                ② 展开记录数应恒等于 accepted + dropped（过滤逻辑守恒）
          if ((beat_cnt != st_beats) ||
              ((accepted + dropped) != (beat_cnt * 32'(RECS_PER_BEAT))))
            bus_ovf <= 1'b1;
          done <= 1'b1;                      // 本窗扫描完成（1 拍）
        end
      endcase
    end
  end

  // TODO(rtl): 双路输出（每拍 2 条）以消除背压、恢复满带宽读（见 docs/高吞吐微架构.md）。
endmodule

