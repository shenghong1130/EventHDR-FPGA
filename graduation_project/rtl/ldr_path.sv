// ============================================================================
// ldr_path —— APS 帧 → LDR 张量（ROI 裁剪 + 颜色重排，无 gamma、无 resize）
//
//   EFHI-03 口径：uint8 → uint8、scale = 1/255 → 输出与裁剪后原像素逐字节相同，
//   因此本通路 = 按行读 APS + 颜色顺序重排（BGR↔RGB 可配）+ HWC 打包写。
//
//   实现（M1 功能基线）：
//     S_RD_REQ/S_RD : 每行整行读（aps_stride 字节，天然 beat 对齐）→ 行缓冲
//     S_WR_REQ/WAIT : 逐 32B beat 组装（BGR→RGB 逐字节重排）→ 经 out 通道写
//     · 整行读避免 ROI 起点（roi_x0*3=720B）的非对齐突发问题
//     · 读请求电平保持直到被接受（与 absmax_quant 同约定，避免 mux 忙时丢失）
//
//   输出 KPI：2400 B/行 = 75 beat（32B），行起址 32B 对齐（out_addr 需 32B 对齐）
// ============================================================================
`include "efhi_preprocess_defs.svh"

module ldr_path #(
  parameter int DATA_W = 256
)(
  input  logic        clk,
  input  logic        reset_n,

  input  logic        start,
  input  logic [63:0] aps_base,
  input  logic [31:0] aps_stride,        // 1280*3 = 3840
  input  logic [15:0] roi_x0, roi_y0,    // 240 / 60
  input  logic [15:0] out_w, out_h,      // 800 / 600
  input  logic        input_bgr,         // FLAGS[5]：输入 BGR → 输出 RGB
  input  logic        ldr_enable,        // FLAGS[1]
  // FLAGS[2]：APS 分辨率是输出（DVS 坐标系）的 3 倍 ⇒ 先做 3×3 面积平均（等价 cv::resize INTER_AREA）
  //   规则（已全域验证 100% 吻合金标）：out = (Σ9 + 4) * 1821 >> 14
  //   读法：整输入行（aps_stride 字节，天然 32B 对齐）；输出行 r ← 输入行 3*(roi_y0+r) .. +2
  //   列映射：输出列 c 的 9 个源字节在行内偏移 9*roi_x0 + 9c + {0..8}（行长 ≡ 0 mod 9 时按组对齐 ✓）
  //   resize_en=0 时本通路与既有一致（逐字节 ✓）
  input  logic        resize_en,          // FLAGS[2]
  input  logic [63:0] out_addr,

  // ---------------- 读 APS 行（经 axi_master_mux 的 APS 通道）
  output logic        rd_req,
  output logic [63:0] rd_addr,
  output logic [15:0] rd_bytes,
  input  logic [DATA_W-1:0] rd_data,
  input  logic        rd_valid,
  input  logic        rd_last,
  // ★背压：1 = 本模块可以接收下一个 beat（下游据此拉低 m_tready）
  //   1:1 走 S_RD，resize 走 S_R3_RD；只有在这两个接收态才拉高。
  //   ★必要性：原 mux 一次只给 8 拍（行缓冲 128 拍绰绰有余），换成 DataMover
  //     一次推整行 120 拍后，必须由本模块显式节流，否则接收态一过数据就被丢。
  output logic        rd_ready,

  // ---------------- 写 LDR 输出（经 axi_master_mux 的 out 通道）
  output logic        wr_req,
  output logic [63:0] wr_addr,
  output logic [DATA_W-1:0] wr_data,
  output logic [DATA_W/8-1:0] wr_strb,
  input  logic        wr_gnt,
  input  logic        wr_done,

  output logic [15:0] row_idx,
  output logic        busy,
  output logic        done,
  // ★调试（只读）：前两行收到 rd_last 时的拍数与地址，用于板级定位
  output logic [31:0] dbg_r0_beats,
  output logic [31:0] dbg_r1_beats,
  output logic [31:0] dbg_r1_addr,
  // 列相位探针（row0 / col0 时刻）
  output logic [31:0] dbg_col_a,
  output logic [31:0] dbg_col_b,
  output logic [31:0] dbg_sum
);
  localparam int BEAT_BYTES = DATA_W / 8;

  logic [31:0] dbg_r0_beats_q, dbg_r1_beats_q, dbg_r1_addr_q;
  logic [31:0] dbg_col_a_q, dbg_col_b_q, dbg_sum_q;
  assign dbg_col_a = dbg_col_a_q;
  assign dbg_col_b = dbg_col_b_q;
  assign dbg_sum   = dbg_sum_q;
  assign dbg_r0_beats = dbg_r0_beats_q;
  assign dbg_r1_beats = dbg_r1_beats_q;
  assign dbg_r1_addr  = dbg_r1_addr_q;

  localparam logic [3:0] S_IDLE    = 4'd0,
                        S_RD_REQ  = 4'd1,
                        S_RD      = 4'd2,
                        S_WR_REQ  = 4'd3,
                        S_WR_WAIT = 4'd4,
                        S_DONE    = 4'd5,
                        // resize3x3（FLAGS[2]）：一次读 3 行 → 逐列 3×3 面积平均 → 32B 节拍发
                        S_R3_RD_REQ = 4'd6,
                        S_R3_RD     = 4'd7,
                        S_R3_COL    = 4'd8;

  logic [3:0]  state;
  logic [15:0] row;
  logic [10:0] rbeat;                    // 读 beat 计数（1:1 0..119；resize 3 行 0..1079）
  logic [10:0] col;                      // resize：输出列计数（0..out_w）
  logic [5:0]  ob_n;                     // resize：输出暂存字节数（0..33）
  logic [7:0]  ob [0:33];                // resize：输出暂存（每列压 3 字节；≥32 即发一个节拍）
  logic [7:0]  wbeat;                    // 写 beat 计数（0..74）
  logic [7:0]  wr_out;                   // 写通道在途 beat 数（gnt 计入 / done 扣除；收尾排空用）
  logic        rd_hold;                  // 读请求保持（电平，直到被接受）

  // 源行缓冲：按 AXI beat 粒度存（32B × 128 = 4096 B ≥ 3840 B 需求）
  //   ⚠ 旧实现为 logic[7:0] srcbuf[0:4095] + 组装时 32 字节并行读 →
  //     Vivado 推断出 32 个 4096:1 组合 mux，Block RAM/LUTRAM/SRL 全部为 0，
  //     实测占 283,375 LUT（占全设计 81%，导致 LUT 超容 102.68%）。
  //     改为 beat 粒度后只有少量固定读口 → 可被推断为 BRAM。
  // ---- 行缓冲（v2 拆分版：让综合可推断 BRAM ✓）--------------------------------------
  //   ⚠ 失败记录 1：原 srcbuf[0:1087] 被 10 个口访问（1 写 + 1:1 的 3 读 + resize 的 6 读）
  //      ⇒ Vivado 报 [Synth 8-3391] Unable to infer a block/distributed RAM for 'srcbuf_reg'
  //   定案解法：按【行(3) × beat 奇偶(2)】拆成 6 个**独立命名**数组（三维数组会被当成同一存储 ✗）
  //     每组仅 1 读 + 1 写 = 2 口 ⇒ 可推断 ✓；组内索引 = 行内 beat >> 1
  //     读 (b, b+1)：even 读址 = (b+1)>>1（=ceil(b/2)）、odd 读址 = b>>1（=floor(b/2)）
  //     仅**数据级** mux 选先后 ✓（端口级不动 ✓）
  //   1:1 路径改用独立小数组（128 深 ⇒ 分布式 RAM ✓，与原设计一致 ✓）
  //
  //   ⚠ 失败记录 2（v3 修复）：拆成 6 个数组后综合仍报 [Synth 8-7137] both Set and reset
  //      + [Synth 8-4767] dissolved into registers，日志给出**唯一原因**：
  //        "1: RAM is sensitive to asynchronous reset signal. this RTL style is not supported."
  //      ⇒ 数组只要写在带 `negedge reset_n` 的 always_ff 里，无论有无复位赋值，综合一律拒绝 ✗
  //   定案解法（两步，缺一不可）：
  //     (a) 数组的**写/读**全部搬进**独立、无复位**的 always_ff（仅 posedge clk）✓
  //     (b) 读路径加**一级寄存输出**（读址寄存器 ra_* + 数据寄存器 q_*；BRAM 要求读数寄存 ✓）
  //   预取策略（保持节拍不变 ✓）：处理 col / beat n 时读址已指向 col+1 / beat n+1
  //     ⇒ 仍是 1 列/拍（resize）、1 beat/2 拍（1:1），T_LDR 逐拍不变 ✓
  logic [DATA_W-1:0] srcbuf_s [0:127];                 // 1:1 路径专用
  logic [DATA_W-1:0] rb0e [0:191], rb0o [0:191];       // resize 行0 偶/奇拍
  logic [DATA_W-1:0] rb1e [0:191], rb1o [0:191];       // resize 行1 偶/奇拍
  logic [DATA_W-1:0] rb2e [0:191], rb2o [0:191];       // resize 行2 偶/奇拍

  // 读址寄存器（预取 1 拍）——1:1：3-beat 窗口基址；resize：偶/奇组读址（行 0/1/2 共用 ✓）
  logic [6:0] ra_s;
  logic [7:0] ra_e, ra_o;
  logic       rz_lb0_d;                                // 相位位延迟一拍（与寄存数据对齐 ✓）
  // 读数据寄存器（寄存输出 ✓）
  logic [DATA_W-1:0] q_s0, q_s1, q_s2;                 // 1:1：{beat+2, beat+1, beat}
  logic [DATA_W-1:0] q0e, q0o, q1e, q1o, q2e, q2o;     // resize：三行 × 偶/奇

  assign rd_req  = rd_hold;
  // ★背压：只在接收态拉高。S_RD 收满 rd_last 后转 S_WR_REQ，此时必须拉低，
  //   否则 DataMover 还在推的尾拍会因 state 不在 S_RD 而被丢弃。
  assign rd_ready = (state == S_RD) || (state == S_R3_RD);
  assign row_idx = row;

  // 每行 beat 数（32B/beat：3840→120、2400→75，均为整除）
  wire [15:0] rbeats = 16'(aps_stride >> 5);
  wire [15:0] wbeats = 16'(((32'(out_w) * 32'd3)) >> 5);

  // 输出 beat 组装：源偏移 = roi_x0*3 + wbeat*32（720%32=16 → 输出 beat 恒定跨 2~3 个源 beat）
  //   取 3-beat 窗口（768 bit）后按字节切片：srcbuf 只需少量固定读口 → 可推断为 BRAM。
  //   窗口内偏移上界：src_off&31 = 16，字节镜像 q ≤ p+2 → off ≤ 16+31+2 = 49 < 96 ✓
  wire [24:0]         src_off   = 25'(roi_x0) * 25'd3 + 25'(wbeat) * 25'd32;
  wire [6:0]          base_beat = 7'(src_off >> 5);
  // 3-beat 窗口取自**寄存输出**（q_s*）——写/读各自 1 口 ⇒ 可推断 RAM ✓
  wire [3*DATA_W-1:0] win3      = {q_s2, q_s1, q_s0};
  logic [DATA_W-1:0]  wdata_c;
  always_comb begin
    for (int j = 0; j < BEAT_BYTES; j++) begin
      int unsigned p;      // 行内绝对字节位置（源行坐标）
      int unsigned c;      // 像素内通道（0=B,1=G,2=R）
      int unsigned q;      // 换序后的源字节位置
      int unsigned off;    // 3-beat 窗口内的字节偏移
      p   = src_off + 25'(j);
      c   = p % 3;         // 注意：32 与 3 不同余 → 必须按绝对位置算相位
      q   = input_bgr ? (p - c + (25'd2 - 25'(c))) : p;   // B<->R 交换
      off = q - {base_beat, 5'b0};
      wdata_c[j*8 +: 8] = win3[off*8 +: 8];
    end
  end

  // ★★ 关键修复：把一次 3 行读补齐到 DataMover 单命令上限（2,048 B）的整数倍
  localparam int unsigned DM_BTT_MAX = 2048;
  wire [31:0] r3_bytes_raw = 32'd3 * 32'(aps_stride);
  wire [31:0] r3_pad       = (32'(DM_BTT_MAX) - (r3_bytes_raw % 32'(DM_BTT_MAX))) % 32'(DM_BTT_MAX);
  wire [31:0] r3_bytes_pad = r3_bytes_raw + r3_pad;
  wire [10:0] r3_beats_raw = 11'(r3_bytes_raw >> 5);

  // ---- resize3x3：列映射与面积平均（组合）------------------------------------------
  //   输出列 col 的 9 个源字节（3 像素 × 3 通道）在行内偏移 = 9*roi_x0 + 9*col + {0..8}
  //   三行连续存放（行距 = aps_stride）；每通道 9 抽头求和 → out = (Σ9+4)*1821>>14
  //   （规则已全域验证 100% 吻合 cv::resize INTER_AREA 金标 ✓）
  wire [31:0] rz_b0 = 32'd9 * 32'(roi_x0) + 32'd9 * 32'(col);
  wire [31:0] rz_b1 = 32'(aps_stride)   + rz_b0;
  wire [31:0] rz_b2 = 2*32'(aps_stride) + rz_b0;
  // 行内 beat（三行共用同一行内偏移 rz_b0 ✓）
  // 预取址（= 下一列的址）：cc = col+1；列 0 的址单独由 rz_*_c0 给（S_R3_RD_REQ 时 col 尚未生效 ✓）
  wire [31:0] rz_lb_n  = (32'd9 * 32'(roi_x0) + 32'd9 * (32'(col) + 32'd1)) >> 5;
  wire [7:0]  rz_ge_n  = 8'((rz_lb_n + 32'd1) >> 1);
  wire [7:0]  rz_go_n  = 8'(rz_lb_n >> 1);
  wire [31:0] rz_lb_c0 = (32'd9 * 32'(roi_x0)) >> 5;                    // 列 0
  wire [7:0]  rz_ge_c0 = 8'((rz_lb_c0 + 32'd1) >> 1);
  wire [7:0]  rz_go_c0 = 8'(rz_lb_c0 >> 1);
  // 取 (lb, lb+1) 两拍：lb 偶 ⇒ (even, odd)；lb 奇 ⇒ (odd, even)
  //   v3：数据来自**寄存输出** q_*，故相位用延迟一拍的 rz_lb0_d 选先后（仅数据级 mux ✓ 每数组仍 1 读 ✓）
  wire [2*DATA_W-1:0] rz_w0 = rz_lb0_d ? {q0e, q0o} : {q0o, q0e};
  wire [2*DATA_W-1:0] rz_w1 = rz_lb0_d ? {q1e, q1o} : {q1o, q1e};
  wire [2*DATA_W-1:0] rz_w2 = rz_lb0_d ? {q2e, q2o} : {q2o, q2e};
  wire [4:0]  rz_o0 = 5'(rz_b0 & 32'h1F);
  wire [4:0]  rz_o1 = 5'(rz_b1 & 32'h1F);
  wire [4:0]  rz_o2 = 5'(rz_b2 & 32'h1F);

  function automatic logic [7:0] rz_pick(input logic [2*DATA_W-1:0] w, input logic [4:0] o,
                                         input int dx, input int ch);
    rz_pick = w[(32'(o) + 32'(3*dx + ch)) * 8 +: 8];
  endfunction

  logic [11:0] rz_s [0:2];
  always_comb begin
    for (int ch = 0; ch < 3; ch++) begin
      rz_s[ch] = 12'(rz_pick(rz_w0, rz_o0, 0, ch)) + 12'(rz_pick(rz_w0, rz_o0, 1, ch))
               + 12'(rz_pick(rz_w0, rz_o0, 2, ch))
               + 12'(rz_pick(rz_w1, rz_o1, 0, ch)) + 12'(rz_pick(rz_w1, rz_o1, 1, ch))
               + 12'(rz_pick(rz_w1, rz_o1, 2, ch))
               + 12'(rz_pick(rz_w2, rz_o2, 0, ch)) + 12'(rz_pick(rz_w2, rz_o2, 1, ch))
               + 12'(rz_pick(rz_w2, rz_o2, 2, ch));
    end
  end

  wire [7:0] rz_y0 = 8'((24'(rz_s[0] + 12'd4) * 24'd1821) >> 14);
  wire [7:0] rz_y1 = 8'((24'(rz_s[1] + 12'd4) * 24'd1821) >> 14);
  wire [7:0] rz_y2 = 8'((24'(rz_s[2] + 12'd4) * 24'd1821) >> 14);
  wire [7:0] rz_ob0 = input_bgr ? rz_y2 : rz_y0;      // 通道交换（BGR→RGB）
  wire [7:0] rz_ob1 = rz_y1;
  wire [7:0] rz_ob2 = input_bgr ? rz_y0 : rz_y2;

  // 输出暂存头 32 字节 → 一个写节拍
  logic [DATA_W-1:0] ob_beat;
  always_comb begin
    ob_beat = {DATA_W{1'b0}};
    for (int j = 0; j < BEAT_BYTES; j++) ob_beat[j*8 +: 8] = ob[j];
  end

  // ---- 存储体：**独立、无复位**的读写进程（BRAM 推断前提 ✓）----------------------------
  //   ⚠ 禁止把数组写回下面的异步复位 always_ff —— 否则 [Synth 8-4767] 全部落成触发器 ✗
  always_ff @(posedge clk) begin
    // 写 ①：1:1 行缓冲（按 beat 粒度，整拍存入 ✓）
    if (state == S_RD && rd_valid) srcbuf_s[rbeat[6:0]] <= rd_data;
    // 写 ②：resize 三行 × 偶/奇（每数组仅 1 写口 ✓）
    if (state == S_R3_RD && rd_valid && (rbeat < r3_beats_raw)) begin
      logic [15:0] rw_rb;              // 每行 beat 数 = stride>>5
      logic        rw_r0, rw_r1;
      logic [31:0] rw_lb;
      logic [7:0]  rw_g;
      rw_rb = 16'(aps_stride >> 5);
      rw_r0 = (rbeat >= 32'(rw_rb));
      rw_r1 = (rbeat >= 32'(16'(2) * rw_rb));
      rw_lb = 32'(rbeat) - (rw_r1 ? 32'(16'(2) * rw_rb) : (rw_r0 ? 32'(rw_rb) : 32'd0));
      rw_g  = 8'(rw_lb >> 1);
      if (!rw_r0) begin
        if (!rw_lb[0]) rb0e[rw_g] <= rd_data; else rb0o[rw_g] <= rd_data;
      end else if (!rw_r1) begin
        if (!rw_lb[0]) rb1e[rw_g] <= rd_data; else rb1o[rw_g] <= rd_data;
      end else begin
        if (!rw_lb[0]) rb2e[rw_g] <= rd_data; else rb2o[rw_g] <= rd_data;
      end
    end
    // 读：寄存输出（每数组 1 读口 ✓）——地址来自上面 FSM 的**预取**寄存器 ra_*
    q_s0 <= srcbuf_s[ra_s];
    q_s1 <= srcbuf_s[ra_s + 7'd1];
    q_s2 <= srcbuf_s[ra_s + 7'd2];
    q0e  <= rb0e[ra_e];  q0o <= rb0o[ra_o];
    q1e  <= rb1e[ra_e];  q1o <= rb1o[ra_o];
    q2e  <= rb2e[ra_e];  q2o <= rb2o[ra_o];
    // ★列相位捕获：row0 / col0 时刻
    if (state == S_R3_COL && col == 11'd0 && row == 16'd0) begin
      dbg_col_a_q <= {14'(rz_b0), rz_o0, 8'(ra_e), 5'(ra_o)};
      dbg_col_b_q <= rz_w0[31:0];
      dbg_sum_q   <= {8'b0, 12'(rz_s[2]), 12'(rz_s[0])};
    end
    // ★调试捕获：记录第 0/1 行收完（rd_last）时的拍数与地址
    if (state == S_R3_RD && rd_valid && rd_last) begin
      if (row == 16'd0) dbg_r0_beats_q <= 32'(rbeat) + 32'd1;
      if (row == 16'd1) begin
        dbg_r1_beats_q <= 32'(rbeat) + 32'd1;
        dbg_r1_addr_q  <= rd_addr[31:0];
      end
    end
  end

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      state   <= S_IDLE;
      row     <= 16'h0;
      rbeat   <= 8'h0;
      wbeat   <= 8'h0;
      rd_hold <= 1'b0;
      wr_req  <= 1'b0;
      busy    <= 1'b0;
      done    <= 1'b0;
      wr_data <= {DATA_W{1'b0}};
      wr_strb <= {DATA_W/8{1'b0}};
      wr_addr <= 64'h0;
      ra_s    <= 7'h0;
      ra_e    <= 8'h0;
      ra_o    <= 8'h0;
      rz_lb0_d <= 1'b0;
    end else begin
      done <= 1'b0;

      case (state)
        S_IDLE: if (start && ldr_enable) begin
          state <= resize_en ? S_R3_RD_REQ : S_RD_REQ;   // resize 模式走 3 行面积平均
          busy  <= 1'b1;
          row   <= 16'h0;
          wbeat <= 8'h0;
          col   <= 11'h0;
          ob_n  <= 6'h0;
        end

        // 发起整行读：源地址 = aps_base + (roi_y0 + row)*stride
        S_RD_REQ: begin
          rd_addr  <= aps_base + 64'(16'(roi_y0 + row)) * 64'(aps_stride);
          rd_bytes <= 16'(aps_stride);
          rbeat    <= 8'h0;
          rd_hold  <= 1'b1;
          ra_s     <= base_beat;                 // 预取 beat0 窗口（wbeat=0 ✓）
          state    <= S_RD;
        end

        S_RD: begin
          if (rd_valid) begin
            rd_hold <= 1'b0;                       // 请求已被接受
            rbeat <= rbeat + 8'd1;                 // 整拍存入见无复位读写进程（BRAM ✓）
            if (rd_last) state <= S_WR_REQ;
          end
        end

        // 逐 beat 组装并请求写（**不等 done**：gnt 即推进；数据已在 mux 授权时锁存）
        S_WR_REQ: begin
          wr_req  <= 1'b1;
          wr_addr <= out_addr + 64'(row) * 64'(32'(out_w) * 32'd3)
                              + 64'(wbeat) * 64'(BEAT_BYTES);
          wr_data <= resize_en ? ob_beat : wdata_c;    // resize：来自面积平均结果暂存
          wr_strb <= {(DATA_W/8){1'b1}};
          ra_s    <= base_beat + 7'd1;            // 预取下一 beat 窗口（1 beat/2 拍不变 ✓）
          state   <= S_WR_WAIT;
        end

        S_WR_WAIT: begin
          if (wr_gnt) begin
            wr_req <= 1'b0;                        // 被接受（数据已锁存 → 行缓冲可安全覆盖）
            if (resize_en) begin
              // resize：发完一个 32B 节拍 → 压缩暂存（剩余 ≤2 字节搬到头部）→ 回列循环
              wbeat <= wbeat + 8'd1;
              ob[0] <= ob[32];
              ob[1] <= ob[33];
              ob_n  <= ob_n - 6'd32;
              state <= S_R3_COL;
            end else if (wbeat == 8'(wbeats - 16'd1)) begin
              // 本行最后一拍已授权 → 立刻去读下一行；写完成在 S_DONE 处汇合
              wbeat <= 8'h0;
              if (row == 16'(out_h - 16'd1)) state <= S_DONE;
              else begin
                row   <= row + 16'd1;
                state <= S_RD_REQ;
              end
            end else begin
              wbeat <= wbeat + 8'd1;
              state <= S_WR_REQ;
            end
          end
        end

        S_DONE: begin
          if (wr_out == 8'd0) begin                // 等写通道全部落地（done 归零）再报完成
            busy  <= 1'b0;
            done  <= 1'b1;
            state <= S_IDLE;
          end
        end
        // ------------------------------------------------ resize3x3（一次读 3 行）
        S_R3_RD_REQ: begin
          // 输出行 row ← 输入行 3*(roi_y0+row) 起 3 行（连续，读长 3*stride）
          rd_addr  <= aps_base + 64'(16'(3*(roi_y0 + row))) * 64'(aps_stride);
          rd_bytes <= 16'(r3_bytes_pad);        // ★补齐到 2048 整数倍
          rbeat    <= 11'h0;
          col      <= 11'h0;
          ob_n     <= 6'h0;
          wbeat    <= 8'h0;
          rd_hold  <= 1'b1;
          ra_e     <= rz_ge_c0;                  // 预取「列 0」窗口（读过程长 ⇒ 读完即为终值 ✓）
          ra_o     <= rz_go_c0;
          rz_lb0_d <= rz_lb_c0[0];
          state    <= S_R3_RD;
        end

        S_R3_RD: begin
          if (rd_valid) begin
            rd_hold <= 1'b0;
            rbeat <= rbeat + 11'd1;              // 三行写入见无复位读写进程（每数组 1 写口 ✓）
            if (rd_last) state <= S_R3_COL;
          end
        end

        S_R3_COL: begin
          if (col >= 11'(out_w)) begin
            if (ob_n == 6'h0) begin                    // 列压完且全部发出 → 本输出行完成
              if (row == 16'(out_h - 16'd1)) state <= S_DONE;
              else begin
                row   <= row + 16'd1;
                state <= S_R3_RD_REQ;
              end
            end else state <= S_WR_REQ;                // 残余（正常为 0：out_w*3 恰为 32 的倍数）
          end else begin
            ob[ob_n]     <= rz_ob0;                    // 本列 3 字节（含通道交换；数据来自寄存读 ✓）
            ob[ob_n + 1] <= rz_ob1;
            ob[ob_n + 2] <= rz_ob2;
            ob_n <= ob_n + 6'd3;
            col  <= col + 11'd1;
            ra_e <= rz_ge_n;                           // 预取下一列窗口（仍 1 列/拍 ✓）
            ra_o <= rz_go_n;
            rz_lb0_d <= rz_lb_n[0];
            if ((ob_n + 6'd3) >= 6'd32) state <= S_WR_REQ;   // 攒够一个 32B 节拍 → 发
          end
        end

        default: state <= S_IDLE;
      endcase
    end
  end

  // ---- 写通道在途计数（gnt 计入 / done 扣除；同拍净变化为 0）----
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) wr_out <= 8'd0;
    else begin
      if (wr_gnt && !wr_done)      wr_out <= wr_out + 8'd1;
      else if (wr_done && !wr_gnt) wr_out <= wr_out - 8'd1;
    end
  end

  // TODO(rtl): APS 行读可进一步优化（仅读 ROI 列区间 + 32B 对齐处理）；
  // TODO(rtl): 若上游已把 APS 映射到 DVS 坐标系（方案 A），本模块只做裁剪+重排。
endmodule
