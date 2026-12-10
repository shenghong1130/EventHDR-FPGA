import io, subprocess

# ① 回退 mux（上一版"只留 rlast 清 rd_active"会死锁）
subprocess.run(['git', 'checkout', '--', 'rtl/rtl/axi_master_mux_multi.sv'], check=True)
print('mux reverted to baseline')

# ② TB 加 b_quant 探针：只统计【量化遍】期间收到的拍数（期望 300,000）
P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_b_quant' in s:
    print('b_quant probe already present')
else:
    s = s.replace('  int unsigned tb_req_scan  = 0;',
                  '  int unsigned tb_b_quant   = 0;   // 量化遍(S_QUANT)期间收到的拍数，期望 300000\n'
                  '  int unsigned tb_b_scanall = 0;\n'
                  '  int unsigned tb_req_scan  = 0;', 1)
    s = s.replace('    if (dut.scan_rd_valid) tb_b_scan <= tb_b_scan + 1;',
                  '    if (dut.scan_rd_valid) begin\n'
                  '      tb_b_scan <= tb_b_scan + 1;\n'
                  '      // ABS 的 S_QUANT = 3\'d3；量化遍收到的拍数应恰好 300,000\n'
                  '      if (dut.u_absmax_quant.state == 3\'d3) tb_b_quant <= tb_b_quant + 1;\n'
                  '    end', 1)
    s = s.replace('        $display("[tb] ARC2: req_scan=%0d arlen_sum=%0d ar_full=%0d ar_short=%0d",\n'
                  '                 tb_req_scan, tb_arlen_sum, tb_ar_full, tb_ar_short);',
                  '        $display("[tb] ARC2: req_scan=%0d arlen_sum=%0d ar_full=%0d ar_short=%0d",\n'
                  '                 tb_req_scan, tb_arlen_sum, tb_ar_full, tb_ar_short);\n'
                  '        $display("[tb] ARC3: b_quant=%0d (expect 300000)", tb_b_quant);', 1)
    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
    print('b_quant probe inserted')
