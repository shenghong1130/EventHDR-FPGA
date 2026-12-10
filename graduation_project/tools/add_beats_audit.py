import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_beats_bad' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_ar_beyond = 0;',
              '  int unsigned tb_beats_bad = 0;   // ARLEN+1 与 ifq 条目 beats 不一致的次数\n'
              '  int unsigned tb_beats_hi  = 0;   // 条目 beats > ARLEN+1（会多收拍）\n'
              '  int unsigned tb_beats_lo  = 0;   // 条目 beats < ARLEN+1（会少收拍）\n'
              '  int unsigned tb_ar_beyond = 0;', 1)

old = "      if (dut.u_axi_mux.rd_kind_q == 3'd1) begin"
new = """      // ★ 2026-10-22：ARLEN+1 与 ifq 条目 beats 必须相等（否则计数会多/少拍）
      if ((32'(dut.m_axi_arlen) + 32'd1) != 32'(dut.u_axi_mux.ifq_beats[dut.u_axi_mux.ifq_wp])) begin
        tb_beats_bad <= tb_beats_bad + 1;
        if (32'(dut.u_axi_mux.ifq_beats[dut.u_axi_mux.ifq_wp]) > (32'(dut.m_axi_arlen) + 32'd1))
          tb_beats_hi <= tb_beats_hi + 1;
        else
          tb_beats_lo <= tb_beats_lo + 1;
      end
      if (dut.u_axi_mux.rd_kind_q == 3'd1) begin"""
assert old in s
s = s.replace(old, new, 1)

old2 = '        $display("[tb] ARC4: ar_beyond=%0d ar_dup=%0d ar_off_grid=%0d",'
assert old2 in s
s = s.replace(old2,
              '        $display("[tb] ARC5: beats_bad=%0d (hi=%0d lo=%0d)", tb_beats_bad, tb_beats_hi, tb_beats_lo);\n'
              + old2, 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('beats audit probe inserted')
