import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_over_seg' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_end_over  = 0;',
              '  int unsigned tb_over_seg  = 0;   // 段拍数 > 当时剩余拍数（收口失败）\n'
              '  int unsigned tb_over_seg0 = 0;   // 首个超发的段拍数\n'
              '  int unsigned tb_over_rem0 = 0;   // 该段发出时的 rd_rem_q\n'
              '  int unsigned tb_seg_n     = 0;   // SCAN 段总数\n'
              '  int unsigned tb_seg_sum   = 0;   // 段拍数总和（应 = 600000）\n'
              '  int unsigned tb_end_over  = 0;', 1)

old = "      if (!dut.u_axi_mux.sc_rd_active && (dut.u_axi_mux.rd_kind_q == 3'd1)) begin"
new = """      if (!dut.u_axi_mux.sc_rd_active && (dut.u_axi_mux.rd_kind_q == 3'd1)) begin
        // ★ 本段拍数是否超过"当时的剩余拍数"（rd_rem_q 在此拍尚未被扣减）
        tb_seg_n   <= tb_seg_n + 1;
        tb_seg_sum <= tb_seg_sum + 32'(dut.m_axi_arlen) + 32'd1;
        if ((32'(dut.m_axi_arlen) + 32'd1) > dut.u_axi_mux.rd_rem_q) begin
          tb_over_seg <= tb_over_seg + 1;
          if (tb_over_seg == 0) begin
            tb_over_seg0 <= 32'(dut.m_axi_arlen) + 32'd1;
            tb_over_rem0 <= dut.u_axi_mux.rd_rem_q;
          end
        end"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('        $display("[tb] ARCC:', '        $display("[tb] ARCD: over_seg=%0d (first %0d beats vs rem %0d) seg_n=%0d seg_sum=%0d",\n'
              '                 tb_over_seg, tb_over_seg0, tb_over_rem0, tb_seg_n, tb_seg_sum);\n'
              '        $display("[tb] ARCC:', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('over-segment probe inserted')
