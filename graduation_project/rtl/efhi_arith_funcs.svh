// ============================================================================
// efhi_arith_funcs.svh —— 整数算术函数库（与 Python 参考模型逐位一致）
//
//   用法：在需要的 module 内部 `include（本文件无 include guard，可多次包含）
//
//   口径来源：model/preprocess_ref.py
//     * rint_div_half_even(num, den)  → div_round_half_even
//     * trunc_div(a, b)               → div_trunc
//     * int32 饱和                    → sat_add32
//
//   说明：当前为**组合实现**（仿真/正确性优先）；综合时替换为流水除法器
//         （见 docs/高吞吐微架构.md §2 的 K_Q 倒数乘法变体，两模式可切换）。
// ============================================================================

// ---- round_half_even(num / den)，den > 0；num 为有符号 ---------------------------------
function automatic logic signed [63:0] div_round_half_even(input logic signed [63:0] num,
                                                           input logic [31:0]       den);
  logic        s;
  logic [63:0] a, q, r, two_r;
  begin
    if (den == 32'd0) begin
      div_round_half_even = 64'sd0;
    end else begin
      s     = num[63];
      a     = s ? (~num + 64'd1) : num[63:0];       // |num|
      q     = a / {32'b0, den};
      r     = a % {32'b0, den};
      two_r = r << 1;
      if ((two_r > {32'b0, den}) || ((two_r == {32'b0, den}) && (q[0] == 1'b1)))
        q = q + 64'd1;
      div_round_half_even = s ? -$signed(q) : $signed(q);
    end
  end
endfunction

// ---- trunc(num / den) 向零截断，den > 0 ------------------------------------------------
function automatic logic signed [63:0] div_trunc(input logic signed [63:0] num,
                                                 input logic [31:0]       den);
  logic        s;
  logic [63:0] a;
  begin
    if (den == 32'd0) begin
      div_trunc = 64'sd0;
    end else begin
      s = num[63];
      a = s ? (~num + 64'd1) : num[63:0];
      div_trunc = s ? -$signed(a / {32'b0, den}) : $signed(a / {32'b0, den});
    end
  end
endfunction

// ---- int32 饱和加法（返回 {sat_flag, sum[31:0]}；iverilog 不支持 function output 参数）----
function automatic logic [32:0] sat_add32(input logic signed [31:0] a,
                                          input logic signed [31:0] b);
  logic signed [32:0] s;
  begin
    s = {a[31], a} + {b[31], b};
    if (s > 33'sd2147483647)       sat_add32 = {1'b1, 32'sh7FFFFFFF};
    else if (s < -33'sd2147483648) sat_add32 = {1'b1, 32'sh80000000};
    else                           sat_add32 = {1'b0, s[31:0]};
  end
endfunction
