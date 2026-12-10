import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_dbg_rem' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_seq_bad0 = 0;',
              '  int unsigned tb_dbg_rem = 0, tb_dbg_act = 0, tb_dbg_ifq = 0, tb_dbg_len = 0, tb_dbg_st = 0;\n'
              '  int unsigned tb_dbg_kind = 0, tb_dbg_rdst = 0;\n'
              '  int unsigned tb_seq_bad0 = 0;', 1)

old = """          if (tb_seq_bad == 0) begin
            tb_seq_bad0 <= dut.m_axi_araddr[31:0];
            tb_seq_exp0 <= tb_exp_addr[31:0];
          end"""
new = """          if (tb_seq_bad == 0) begin
            tb_seq_bad0 <= dut.m_axi_araddr[31:0];
            tb_seq_exp0 <= tb_exp_addr[31:0];
            tb_dbg_rem  <= dut.u_axi_mux.rd_rem_q;
            tb_dbg_act  <= {31'd0, dut.u_axi_mux.rd_active};
            tb_dbg_ifq  <= dut.u_axi_mux.ifq_cnt;
            tb_dbg_len  <= 32'(dut.m_axi_arlen);
            tb_dbg_st   <= {29'd0, dut.u_axi_mux.rd_st};
            tb_dbg_kind <= {29'd0, dut.u_axi_mux.rd_kind_q};
          end"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('        $display("[tb] ARC8: seq_bad=%0d (first: addr=%08x expect=%08x)",\n'
              '                 tb_seq_bad, tb_seq_bad0, tb_seq_exp0);',
              '        $display("[tb] ARC8: seq_bad=%0d (first: addr=%08x expect=%08x)",\n'
              '                 tb_seq_bad, tb_seq_bad0, tb_seq_exp0);\n'
              '        $display("[tb] ARC9: rem=%0d act=%0d ifq=%0d arlen=%0d rd_st=%0d kind=%0d",\n'
              '                 tb_dbg_rem, tb_dbg_act, tb_dbg_ifq, tb_dbg_len, tb_dbg_st, tb_dbg_kind);', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('seq detail capture inserted')
