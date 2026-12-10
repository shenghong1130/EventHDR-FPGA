import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_seg_scan_n' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_over_seg  = 0;',
              '  int unsigned tb_seg_scan_n  = 0, tb_seg_scan_bt  = 0;   // S_SCAN 期间的段数/拍数\n'
              '  int unsigned tb_seg_quant_n = 0, tb_seg_quant_bt = 0;   // S_QUANT 期间的段数/拍数\n'
              '  int unsigned tb_seg_over_n  = 0, tb_seg_over_bt  = 0;   // 其余阶段（S_BROAD/S_RECIP等）\n'
              '  int unsigned tb_over_seg  = 0;', 1)

old = "        tb_seg_n   <= tb_seg_n + 1;"
new = """        tb_seg_n   <= tb_seg_n + 1;
        // ★ 按 ABS 所处阶段分账：S_SCAN=1, S_QUANT=3，其余归入 over
        case (dut.u_absmax_quant.state)
          3'd1: begin tb_seg_scan_n  <= tb_seg_scan_n  + 1; tb_seg_scan_bt  <= tb_seg_scan_bt  + 32'(dut.m_axi_arlen) + 32'd1; end
          3'd3: begin tb_seg_quant_n <= tb_seg_quant_n + 1; tb_seg_quant_bt <= tb_seg_quant_bt + 32'(dut.m_axi_arlen) + 32'd1; end
          default: begin tb_seg_over_n <= tb_seg_over_n + 1; tb_seg_over_bt <= tb_seg_over_bt + 32'(dut.m_axi_arlen) + 32'd1; end
        endcase"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('        $display("[tb] ARCD:',
              '        $display("[tb] ARCE: S_SCAN %0d 段/%0d 拍 | S_QUANT %0d 段/%0d 拍 | 其他 %0d 段/%0d 拍",\n'
              '                 tb_seg_scan_n, tb_seg_scan_bt, tb_seg_quant_n, tb_seg_quant_bt, tb_seg_over_n, tb_seg_over_bt);\n'
              '        $display("[tb] ARCD:', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('epoch probe inserted')
