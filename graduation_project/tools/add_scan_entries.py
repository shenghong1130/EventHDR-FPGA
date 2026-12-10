import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_scan_entries' in s:
    print('already present')
    raise SystemExit

s = s.replace('  logic [31:0] tb_h_a0 = 0',
              '  int unsigned tb_scan_entries = 0;   // 进入 S_SCAN 的次数（应 1）\n'
              '  int unsigned tb_start_n      = 0;   // start 脉冲次数（应 1）\n'
              '  int unsigned tb_quant_entries= 0;   // 进入 S_QUANT 的次数（应 1）\n'
              '  logic [2:0]  tb_st_d = 3\'d0;\n'
              '  logic [31:0] tb_h_a0 = 0', 1)

old = "    tb_req_d <= dut.scan_rd_req;"
new = """    tb_req_d <= dut.scan_rd_req;
    // ★ 状态机进入次数：S_IDLE=0 S_SCAN=1 S_QUANT=3
    tb_st_d <= dut.u_absmax_quant.state;
    if (dut.u_absmax_quant.state != tb_st_d) begin
      if (dut.u_absmax_quant.state == 3'd1) tb_scan_entries  <= tb_scan_entries + 1;
      if (dut.u_absmax_quant.state == 3'd3) tb_quant_entries <= tb_quant_entries + 1;
    end
    if (dut.u_absmax_quant.start && (dut.u_absmax_quant.state == 3'd0)) begin
      if (!tb_start_seen) tb_start_n <= tb_start_n + 1;
      tb_start_seen <= 1'b1;
    end else if (!dut.u_absmax_quant.start) tb_start_seen <= 1'b0;"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('  int unsigned tb_scan_entries = 0;',
              '  logic        tb_start_seen   = 1\'b0;\n  int unsigned tb_scan_entries = 0;', 1)

s = s.replace('        $display("[tb] ARCG:',
              '        $display("[tb] ARCH: scan_entries=%0d quant_entries=%0d start=%0d (应各 1)",\n'
              '                 tb_scan_entries, tb_quant_entries, tb_start_n);\n'
              '        $display("[tb] ARCG:', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('scan-entry probe inserted')
