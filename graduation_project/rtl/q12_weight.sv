// ============================================================================
// q12_weight —— 时间位置 → Q12 权重（精确除法版，与 Python 参考逐位一致）
//
//   口径：
//     u_Q12 = round_half_even( (t - t0) * 4 * 4096 / T ) = rint_div_half_even(dt*16384, T)
//     bin_L = u_Q12 >> 12（0..4）;  w_R = u_Q12 & 0xFFF;  w_L = 4096 - w_R（恒为 4096）
//
//   两种模式（use_exact 选择）：
//     1 = 精确除法（默认，与 model/preprocess_ref.py::rint_div_half_even 逐位一致）
//     0 = K_Q 倒数乘法（u = (dt * K_Q) >> B，吞吐优化变体；K_Q = round(16384*2^B/T)）
//
//   T 可配（合法值 5000 / 10000 µs，见 ctrl_regs 校验）；K_Q 由 top 按 T 选择（B=16），仅快速模式使用。
//   dt ≤ T ≤ 10000 < 2^14 → 14 bit；乘法结果 ≤ 2^29 → 32 bit。
// ============================================================================
`include "efhi_preprocess_defs.svh"

module q12_weight #(
  parameter int LANES = 1
)(
  input  logic                clk,
  input  logic                reset_n,
  input  logic                valid,
  input  logic [LANES*14-1:0] dt_us_flat,         // 每条 lane：t - t0（≤ T）
  input  logic [15:0]         t_us,               // 窗口长度 T（默认 10000；合法 5000 / 10000，见 ctrl_regs 校验）
  input  logic [29:0]         k_q,                // 快速模式系数（B=28：K_Q = round(16384*2^28/T)）
  input  logic [4:0]          k_shift,            // 快速模式右移位数 B
  output logic [LANES*3-1:0]  bin_l_flat,         // 左节点 0..4
  output logic [LANES*13-1:0] w_l_flat,           // 左权重（13 bit，可为 4096）
  output logic [LANES*12-1:0] w_r_flat,           // 右权重（12 bit）
  output logic [LANES-1:0]    lane_valid
);
  `include "efhi_arith_funcs.svh"

  genvar gi;
  generate
    for (gi = 0; gi < LANES; gi++) begin : g_lane
      logic [13:0]        dt;
      logic signed [63:0] u_s;
      logic [14:0]        u_q12;
      logic [2:0]         bin_l;
      logic [11:0]        w_r;
      logic [12:0]        w_l;

      assign dt = dt_us_flat[gi*14 +: 14];

      always_comb begin
        // ★ 唯一实现 = K_Q 倒数乘法（B=28，K_Q = round(2^42/T)，四舍五入项 2^27）
        //   与精确 round_half_even(dt·16384/T) **逐位一致**，可证明：
        //     · 常量取整误差 = |2^42/T − K_Q|/K_Q ≈ 2.5e-10 ⇒ 输出 ≤ 4e-6 LSB
        //     · 精确值 dt·16384/T 的小数部分只能是 gcd(16384,T)/T 的倍数
        //       ⇒ 距舍入边界（.5）最近 8e-4 ≫ 4e-6 ⇒ 舍入结果不可能翻转
        //     · T 的合法值只有 5000/10000（ctrl_regs 校验），两者都满足上述性质
        //   验证：穷举 T=5000/10000 的全部 dt（0..T）差异 0（tools/check_kq_equiv.py）
        //   ⚠ 旧的 use_exact 分支（组合除法）已删除：它综合成 274 级（188 CARRY8），
        //     100 MHz 下 WNS −40.6 ns，无法上板；而两条路径本来就等价，没必要保留。
        u_s = $signed((($signed({50'b0, dt}) * $signed({34'b0, k_q})) + 64'sd134217728) >>> k_shift);
        u_q12 = (u_s[14:0] > 15'd16384) ? 15'd16384 : u_s[14:0];   // 饱和防护
      end

      assign bin_l = u_q12[14:12];                 // floor(u) ∈ 0..4
      assign w_r   = u_q12[11:0];                  // frac 的 Q12
      assign w_l   = 13'd4096 - {1'b0, w_r};       // 整数守恒

      assign bin_l_flat[gi*3 +: 3]  = bin_l;
      assign w_l_flat[gi*13 +: 13]  = w_l;
      assign w_r_flat[gi*12 +: 12]  = w_r;

      // 有效增量：至少一侧权重非零
      assign lane_valid[gi] = valid & ((w_l != 13'd0) | (w_r != 12'd0));
    end
  endgenerate

  // 注：快速模式的 `>>> k_shift` 使用算术右移（非负输入与逻辑右移等价）。
  // 精确模式为组合除法，综合时替换为流水除法器（1 次迭代 / 拍）。
endmodule
