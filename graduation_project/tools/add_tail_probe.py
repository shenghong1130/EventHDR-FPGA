import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_h_addr0' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_rem_max = 0;',
              '  // S_SCAN 尾部三笔段的历史（地址低 32 位 + 拍数）\n'
              '  logic [31:0] tb_h_a0 = 0, tb_h_a1 = 0, tb_h_a2 = 0;\n'
              '  int unsigned tb_h_l0 = 0, tb_h_l1 = 0, tb_h_l2 = 0;\n'
              '  int unsigned tb_same_burst = 0;   // 连续两笔 {addr,arlen} 完全相同\n'
              '  logic [63:0] tb_pa = 0; logic [7:0] tb_pl = 0; logic tb_pv = 0;\n'
              '  int unsigned tb_rem_max = 0;', 1)

old = "        tb_seg_n   <= tb_seg_n + 1;"
new = """        tb_seg_n   <= tb_seg_n + 1;
        // 同笔 burst 重发检测
        if (tb_pv && (dut.m_axi_araddr == tb_pa) && (dut.m_axi_arlen == tb_pl))
          tb_same_burst <= tb_same_burst + 1;
        tb_pa <= dut.m_axi_araddr; tb_pl <= dut.m_axi_arlen; tb_pv <= 1'b1;
        // S_SCAN 尾部历史
        if (dut.u_absmax_quant.state == 3'd1) begin
          tb_h_a2 <= tb_h_a1; tb_h_l2 <= tb_h_l1;
          tb_h_a1 <= tb_h_a0; tb_h_l1 <= tb_h_l0;
          tb_h_a0 <= dut.m_axi_araddr[31:0]; tb_h_l0 <= 32'(dut.m_axi_arlen) + 32'd1;
        end"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('        $display("[tb] ARCF:',
              '        $display("[tb] ARCG: scan_tail  -3: %08x/%0d  -2: %08x/%0d  -1: %08x/%0d  same_burst=%0d",\n'
              '                 tb_h_a2, tb_h_l2, tb_h_a1, tb_h_l1, tb_h_a0, tb_h_l0, tb_same_burst);\n'
              '        $display("[tb] ARCF:', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('tail probe inserted')
