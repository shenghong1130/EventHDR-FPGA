import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_push_scan' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_scan_stall = 0;',
              '  int unsigned tb_push_scan = 0;    // 以 K_SCAN 推出的 ifq 条目数（期望 18,750）\n'
              '  int unsigned tb_push_beats = 0;   // 这些条目声明的拍数总和（期望 600,000）\n'
              '  int unsigned tb_scan_stall = 0;', 1)

old = "      if (dut.u_axi_mux.rd_kind_q == 3'd1) begin"
new = """      // ★ 推入侧口径：AR 握手即推一条 ifq 条目，kind = sc_rd_active ? K_SC : rd_kind_q
      if (!dut.u_axi_mux.sc_rd_active && (dut.u_axi_mux.rd_kind_q == 3'd1)) begin
        tb_push_scan  <= tb_push_scan + 1;
        tb_push_beats <= tb_push_beats + 32'(dut.m_axi_arlen) + 32'd1;
      end
      if (dut.u_axi_mux.rd_kind_q == 3'd1) begin"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('        $display("[tb] ARC6: scan_stall=%0d (旧探针多计的量)", tb_scan_stall);',
              '        $display("[tb] ARC6: scan_stall=%0d", tb_scan_stall);\n'
              '        $display("[tb] ARC7: push_scan=%0d push_beats=%0d (expect 18750 / 600000)",\n'
              '                 tb_push_scan, tb_push_beats);', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('push-side probe inserted')
