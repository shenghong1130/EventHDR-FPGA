import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_max_off' in s:
    print('already present')
    raise SystemExit

# 1) 用真实基址（dut.scratch_cur）判断越界，并记录最远偏移
s = s.replace('  int unsigned tb_ar_beyond = 0;',
              '  int unsigned tb_ar_beyond = 0;\n'
              '  int unsigned tb_max_off   = 0;   // SCAN AR 相对 scratch 基址的最远字节偏移\n'
              '  int unsigned tb_over_off  = 0;   // 首个越界 AR 的偏移（诊断用）', 1)

old = "        if (dut.m_axi_araddr >= (64'h0500_0000 + 64'd9_600_000)) tb_ar_beyond <= tb_ar_beyond + 1;"
new = """        // ★ 用【真实基址】dut.scratch_cur（仿真里 scratch A = 0x00B0_0000，不是我早先假设的 0x0500_0000）
        if (dut.m_axi_araddr >= (dut.scratch_cur + 64'd9_600_000)) tb_ar_beyond <= tb_ar_beyond + 1;
        if ((dut.m_axi_araddr - dut.scratch_cur) > 64'(tb_max_off))
          tb_max_off <= dut.m_axi_araddr - dut.scratch_cur[31:0];
        if ((dut.m_axi_araddr >= (dut.scratch_cur + 64'd9_600_000)) && (tb_ar_beyond == 0))
          tb_over_off <= dut.m_axi_araddr - dut.scratch_cur[31:0];"""
assert old in s
s = s.replace(old, new, 1)

# 2) 错序探针改为按真实基址起算（每个 pass 由 ABS 进 S_IDLE 复位）
s = s.replace("  logic [63:0] tb_exp_addr = 64'h0500_0000;", "  logic [63:0] tb_exp_addr = 64'h0;", 1)
s = s.replace("        if (dut.m_axi_araddr != tb_exp_addr) begin",
              "        if ((tb_exp_addr != 64'h0) && (dut.m_axi_araddr != tb_exp_addr)) begin", 1)

s = s.replace('        $display("[tb] ARC9: rem=%0d act=%0d ifq=%0d arlen=%0d rd_st=%0d kind=%0d",',
              '        $display("[tb] ARCB: ar_beyond=%0d max_off=%0dK over_off=%0dK",\n'
              '                 tb_ar_beyond, tb_max_off >> 10, tb_over_off >> 10);\n'
              '        $display("[tb] ARC9: rem=%0d act=%0d ifq=%0d arlen=%0d rd_st=%0d kind=%0d",', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('probe base corrected -> dut.scratch_cur')
