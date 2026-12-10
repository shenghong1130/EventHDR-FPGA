import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

# 只数【被接受】的拍：valid && rready；另加 stall 计数（valid && !rready）
old = """    if (dut.scan_rd_valid) begin
      tb_b_scan <= tb_b_scan + 1;
      // ABS 的 S_QUANT = 3'd3；量化遍收到的拍数应恰好 300,000
      if (dut.u_absmax_quant.state == 3'd3) tb_b_quant <= tb_b_quant + 1;
    end"""
new = """    // ★ 2026-10-22 修正：只数【被接受】的拍（valid && rready）。
    //   原探针漏了 rready ⇒ 反压时同一拍在总线上保持多拍会被重复计数。
    if (dut.scan_rd_valid && dut.m_axi_rready) begin
      tb_b_scan <= tb_b_scan + 1;
      if (dut.u_absmax_quant.state == 3'd3) tb_b_quant <= tb_b_quant + 1;
    end
    if (dut.scan_rd_valid && !dut.m_axi_rready) tb_scan_stall <= tb_scan_stall + 1;"""
assert old in s, 'probe anchor'
s = s.replace(old, new, 1)

s = s.replace('  int unsigned tb_b_quant   = 0;',
              '  int unsigned tb_scan_stall = 0;  // scan 通道被反压的周期数（旧探针多计的量）\n'
              '  int unsigned tb_b_quant   = 0;', 1)

s = s.replace('        $display("[tb] ARC5: beats_bad=%0d (hi=%0d lo=%0d)", tb_beats_bad, tb_beats_hi, tb_beats_lo);',
              '        $display("[tb] ARC5: beats_bad=%0d (hi=%0d lo=%0d)", tb_beats_bad, tb_beats_hi, tb_beats_lo);\n'
              '        $display("[tb] ARC6: scan_stall=%0d (旧探针多计的量)", tb_scan_stall);', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('beat probe corrected (+ stall counter)')
