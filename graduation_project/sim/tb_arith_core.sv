// ============================================================================
// tb_arith_core —— 算术核心测试台（iverilog 可运行）
//
//   比对对象（期望值来自 Python 参考模型 model/preprocess_ref.py）：
//     1) q12_weight（use_exact=1 精确路径）  ← vectors/weight.hex : dt u_q12
//     2) quant_core（tie_even 与 legacy）    ← vectors/quant.hex  : v m legacy q
//     3) sat_add32（int32 饱和加法）         ← vectors/sat.hex    : a b sum sat
//
//   运行（在 fpga_preprocess_ip/ 目录）：
//     iverilog -g2012 -I rtl/rtl -o build/tb_arith.vvp rtl/rtl/q12_weight.sv \
//              rtl/rtl/quant_core.sv rtl/tb/tb_arith_core.sv
//     vvp build/tb_arith.vvp
// ============================================================================
`timescale 1ns/1ps
`include "efhi_preprocess_defs.svh"

module tb_arith_core;
  `include "efhi_arith_funcs.svh"

  integer fd;
  integer nw, nq, ns, fails;

  // ---------------- q12_weight（LANES=1，K_Q 倒数乘法；B=28，T=10000）
  logic        w_valid = 1'b1;
  logic [13:0] w_dt = 14'd0;
  logic [15:0] w_t = 16'd10000;
  logic [29:0] w_kq = 30'd439804651;     // round(16384·2^28/10000)
  logic [4:0]  w_ks = 5'd28;
  logic [2:0]  w_bin;
  logic [12:0] w_wl;
  logic [11:0] w_wr;
  logic        w_lv;
  logic [14:0] w_got;

  q12_weight #(.LANES(1)) u_q12 (
    .clk(1'b0), .reset_n(1'b1), .valid(w_valid),
    .dt_us_flat(w_dt), .t_us(w_t), .k_q(w_kq), .k_shift(w_ks),
    .bin_l_flat(w_bin), .w_l_flat(w_wl), .w_r_flat(w_wr), .lane_valid(w_lv)
  );

  assign w_got = {w_bin, w_wr};      // u_q12 = {floor(u)[2:0], frac[11:0]}

  // ---------------- quant_core（k127 = 127·floor(2^38/M) 由 TB 组合算出；1 拍流水）
  logic               clk = 1'b0;
  always #5 clk = ~clk;

  logic signed [31:0] q_v = 32'sd0;
  logic [31:0]        q_m = 32'd1;
  logic               q_legacy = 1'b0;
  logic signed [7:0]  q_out;
  logic               q_clip;
  logic [7:0]         q_got;
  logic [45:0]        q_k127;

  assign q_k127 = (q_m == 32'd0) ? 46'd0
                : 46'(127) * 46'(64'd274877906944 / q_m);

  quant_core u_quant (
    .clk(clk), .reset_n(1'b1),
    .v(q_v), .m(q_m), .legacy(q_legacy), .k127(q_k127),
    .q(q_out), .clip_flag(q_clip)
  );

  assign q_got = q_out;

  // ---------------- sat_add32（就地组合调用）
  logic signed [31:0] sa = 32'sd0, sb = 32'sd0, s_sum;
  logic               s_sat;

  always_comb begin
    {s_sat, s_sum} = sat_add32(sa, sb);       // 返回值 = {sat, sum[31:0]}
  end

  // ---------------- 测试主流程
  logic [15:0] dt_in, u_exp;
  logic [31:0] v_in, m_in, l_in, q_exp, a_in, b_in, sum_exp, sat_exp;

  initial begin
    nw = 0; nq = 0; ns = 0; fails = 0;
    #10;

    // ---- 1) 权重（精确路径）
    fd = $fopen("rtl/tb/vectors/weight.hex", "r");
    if (fd == 0) begin
      $display("ERROR: rtl/tb/vectors/weight.hex not found (run tools/gen_vectors.py first)");
      $finish;
    end
    while ($fscanf(fd, "%h %h", dt_in, u_exp) == 2) begin
      w_dt = dt_in[13:0];
      #1;
      if (w_got !== u_exp[14:0]) begin
        fails = fails + 1;
        if (fails <= 10)
          $display("W-FAIL dt=%0d exp=0x%04x got=0x%04x", dt_in, u_exp, {1'b0, w_got});
      end
      nw = nw + 1;
    end
    $fclose(fd);

    // ---- 2) 量化（两种舍入）
    fd = $fopen("rtl/tb/vectors/quant.hex", "r");
    while ($fscanf(fd, "%h %h %h %h", v_in, m_in, l_in, q_exp) == 4) begin
      @(negedge clk);                 // 负沿驱动输入
      q_v      = v_in;
      q_m      = m_in;
      q_legacy = l_in[0];
      repeat (3) @(posedge clk);      // 3 级流水：S1 宽乘 / S2 ×127+取商 / S3 乘回 → 组合出结果
      #1;
      if (q_got !== q_exp[7:0]) begin
        fails = fails + 1;
        if (fails <= 10)
          $display("Q-FAIL v=0x%08x m=%0d legacy=%0d exp=%0d got=%0d",
                   v_in, m_in, l_in[0], $signed(q_exp[7:0]), $signed(q_got));
      end
      nq = nq + 1;
    end
    $fclose(fd);

    // ---- 3) 饱和加法
    fd = $fopen("rtl/tb/vectors/sat.hex", "r");
    while ($fscanf(fd, "%h %h %h %h", a_in, b_in, sum_exp, sat_exp) == 4) begin
      sa = a_in;  sb = b_in;
      #1;
      if ((s_sum !== sum_exp) || (s_sat !== sat_exp[0])) begin
        fails = fails + 1;
        if (fails <= 10)
          $display("S-FAIL a=0x%08x b=0x%08x exp=0x%08x/%0d got=0x%08x/%0d",
                   a_in, b_in, sum_exp, sat_exp[0], s_sum, s_sat);
      end
      ns = ns + 1;
    end
    $fclose(fd);

    $display("--------------------------------------------------");
    $display("weight : %0d cases", nw);
    $display("quant  : %0d cases", nq);
    $display("sat    : %0d cases", ns);
    $display("fails  : %0d", fails);
    if (fails == 0) $display("ARITH_CORE_ALL_PASS");
    else            $display("ARITH_CORE_FAIL");
    $finish;
  end

  // 兜底超时
  initial begin
    #100_000_000;
    $display("ARITH_CORE_TIMEOUT");
    $finish;
  end

endmodule
