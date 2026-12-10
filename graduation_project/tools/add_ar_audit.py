import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_ar_beyond' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_b_quant   = 0;',
              '  int unsigned tb_ar_beyond = 0;   // SCAN AR 地址越过 scratch 末尾\n'
              '  int unsigned tb_ar_dup    = 0;   // SCAN AR 与上一笔同地址（重复受理）\n'
              '  int unsigned tb_ar_off    = 0;   // SCAN AR 地址不在 32B 网格上\n'
              '  logic [63:0] tb_last_ar_addr = 64\'h0;\n'
              '  logic        tb_last_ar_v    = 1\'b0;\n'
              '  int unsigned tb_b_quant   = 0;', 1)

old = """    if (dut.m_axi_arvalid && dut.m_axi_arready) begin
      tb_arlen_sum <= tb_arlen_sum + 32'(dut.m_axi_arlen) + 32'd1;"""
new = """    if (dut.m_axi_arvalid && dut.m_axi_arready) begin
      // ★ SCAN 类 AR 的三个审计量（判断"多出的突发"是什么形态）
      if (dut.u_axi_mux.rd_kind_q == 3'd1) begin
        if (dut.m_axi_araddr >= (64'h0500_0000 + 64'd9_600_000)) tb_ar_beyond <= tb_ar_beyond + 1;
        if ((dut.m_axi_araddr & 64'h1F) != 64'd0)                    tb_ar_off    <= tb_ar_off + 1;
        if (tb_last_ar_v && (dut.m_axi_araddr == tb_last_ar_addr))  tb_ar_dup    <= tb_ar_dup + 1;
        tb_last_ar_addr <= dut.m_axi_araddr;
        tb_last_ar_v    <= 1'b1;
      end
      tb_arlen_sum <= tb_arlen_sum + 32'(dut.m_axi_arlen) + 32'd1;"""
assert old in s, 'always anchor'
s = s.replace(old, new, 1)

old2 = '        $display("[tb] ARC3: b_quant=%0d (expect 300000)", tb_b_quant);'
assert old2 in s
s = s.replace(old2, old2 + '\n'
              '        $display("[tb] ARC4: ar_beyond=%0d ar_dup=%0d ar_off_grid=%0d",\n'
              '                 tb_ar_beyond, tb_ar_dup, tb_ar_off);', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('AR audit probes inserted')
