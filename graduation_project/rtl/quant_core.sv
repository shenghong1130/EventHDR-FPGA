// ============================================================================
// quant_core —— 单元素量化：q = quant(127 * V / M)（**精确**实现，3 拍流水）
//
//   tie_even（默认）: q = round_half_even(127·V / M)
//   legacy（=1）     : q = trunc(127·V / M + 0.5)（向零截断）
//   输出 clip 到 [-128, 127]，越界置 clip_flag（统计用，不视为错误）
//
//   ★ 算法：**倒数乘法 + 余数校正**（非近似；仿真与综合同一份代码）
//
//     K    = floor(2^38 / M)       ← absmax_quant 串行恢复余数除法算出（39 拍，一窗一次）
//     k127 = 127·K                 ← 同处顺带算出（常数乘），故本模块只需**一次**宽乘法
//     q0   = floor(|V|·k127 / 2^38) ⇒ 因 |V| ≤ M：
//              q0 ≥ |127V|/M − |127V|/2^38 ≥ qf − 127·2^31/2^38 = qf − 0.992
//            ⇒ q0 ∈ {qf−1, qf}，**一次**校正即得精确 qf（qf = floor(|127V|/M)）
//     r    = |127V| − qf·M         ← 精确余数（0 ≤ r < M）
//     舍入：tie_even → qf + (2r>M) + (2r==M && qf 奇)
//           legacy   → trunc(127V/M + 0.5) 向零，对负值非对称：
//                        正：qf + (2r ≥ M)；负：qf − (2r < M)，且 |x| ≤ 0.5 时取 0
//     符号：在 |·| 上算完再取负 ⇒ 与原 sign-magnitude 实现一致
//
//   ★ 流水（3 拍）：实测单拍塞不下（两级乘法 + 校正 = 13.9 ns，100 MHz 布线后 WNS −4.2 ns）
//       S1: prod = |V|·k127（DSP 宽乘）
//       S2: a = |V|·127（移位加）；q0 = prod >> 38
//       S3: r = a − q0·M（DSP 乘 + 减）
//       S4(组合): 校正 + 舍入 + 符号 + clip（无乘法，约 3 级逻辑）
//     调用方按"输入拍 t → 输出拍 t+3"消费（absmax_quant 用 3 级 valid 移位对齐）。
//
//   宽度：|V| ≤ M < 2^32；k127 ≤ 127·2^38 < 2^46；|V|·k127 ≤ 127·2^38 < 2^45
// ============================================================================
module quant_core (
  input  logic               clk,
  input  logic               reset_n,
  input  logic signed [31:0] v,           // Q12 int32 体素值（拍 t）
  input  logic [31:0]        m,           // 全局 absmax（> 0；须在 t..t+3 保持不变）
  input  logic               legacy,      // 1 = legacy（+0.5 向零截断）；须保持
  input  logic [45:0]        k127,        // 127·floor(2^38/M)；须保持
  output logic signed [7:0]  q,           // 结果（拍 t+3，组合输出）
  output logic               clip_flag
);
  logic [31:0] uabs;
  assign uabs = v[31] ? (32'(~v) + 32'd1) : 32'(v);

  // ---------------- S1：宽乘（DSP）-------------------------------------------
  logic [31:0] uabs_s1;
  logic [63:0] prod_s1;      // |V|·k127 = |127V|·K
  logic        neg_s1;
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      uabs_s1 <= 32'd0;
      prod_s1 <= 64'd0;
      neg_s1  <= 1'b0;
    end else begin
      uabs_s1 <= uabs;
      prod_s1 <= {32'b0, uabs} * k127;
      neg_s1  <= v[31];
    end
  end

  // ---------------- S2：×127（移位加）+ 取商高位 ------------------------------
  logic [38:0] a_s2;         // |127V|
  logic [38:0] qf_s2;        // ≤ qf
  logic        neg_s2;
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      a_s2   <= 39'd0;
      qf_s2  <= 39'd0;
      neg_s2 <= 1'b0;
    end else begin
      a_s2   <= {7'b0, uabs_s1} * 39'd127;
      qf_s2  <= 39'(prod_s1 >> 38);
      neg_s2 <= neg_s1;
    end
  end

  // ---------------- S3：乘回（DSP）+ 减 → 精确余数 ---------------------------
  logic [39:0] rm_s3;
  logic [38:0] qf_s3;
  logic        neg_s3;
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      rm_s3  <= 40'd0;
      qf_s3  <= 39'd0;
      neg_s3 <= 1'b0;
    end else begin
      rm_s3  <= 40'(a_s2) - 40'(qf_s2) * 40'(m);
      qf_s3  <= qf_s2;
      neg_s3 <= neg_s2;
    end
  end

  // ---------------- S4（组合）：校正 + 舍入 + 符号 + clip ---------------------
  logic [38:0]        qf;
  logic [39:0]        rm;
  logic [40:0]        r2;
  logic [38:0]        qmag;
  logic signed [63:0] tq;

  always_comb begin
    qf = qf_s3;
    rm = rm_s3;
    if (rm >= {8'b0, m}) begin                // 最多一次校正
      qf = qf + 39'd1;
      rm = rm - {8'b0, m};
    end

    r2 = {1'b0, rm} << 1;
    if (legacy) begin
      if (!neg_s3) qmag = qf + 39'(r2 >= {9'b0, m});
      else         qmag = ((qf == 39'd0) && (r2 <= {9'b0, m})) ? 39'd0
                        : (qf - 39'(r2 < {9'b0, m}));
    end else begin
      qmag = qf + 39'((r2 > {9'b0, m}) || ((r2 == {9'b0, m}) && qf[0]));
    end

    tq = neg_s3 ? -$signed({25'b0, qmag}) : $signed({25'b0, qmag});

    if (tq > 64'sd127) begin
      q = 8'sd127;  clip_flag = 1'b1;
    end else if (tq < -64'sd128) begin
      q = -8'sd128; clip_flag = 1'b1;
    end else begin
      q = tq[7:0];  clip_flag = 1'b0;
    end
  end
endmodule
