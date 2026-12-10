import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_rem_max' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_seg_scan_n  = 0',
              '  int unsigned tb_rem_max = 0;   // SCAN AR 处观察到的最大 (rd_rem_q + 本段拍数) = 装载的请求拍数\n'
              '  int unsigned tb_rem_first = 0; // 每遍首段时的装载值（首个样本）\n'
              '  int unsigned tb_seg_scan_n  = 0', 1)

old = "        tb_seg_n   <= tb_seg_n + 1;"
new = """        tb_seg_n   <= tb_seg_n + 1;
        if ((dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_arlen) + 32'd1) > 32'(tb_rem_max))
          tb_rem_max <= dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_arlen) + 32'd1;
        if ((tb_rem_first == 0) && ((dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_arlen) + 32'd1) > 32'd1000))
          tb_rem_first <= dut.u_axi_mux.rd_rem_q + 32'(dut.m_axi_arlen) + 32'd1;"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('        $display("[tb] ARCE:',
              '        $display("[tb] ARCF: rem_max=%0d first_big=%0d (应 300000)", tb_rem_max, tb_rem_first);\n'
              '        $display("[tb] ARCE:', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('rem_max probe inserted')
