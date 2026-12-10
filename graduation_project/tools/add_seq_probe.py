import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_seq_bad' in s:
    print('already present')
    raise SystemExit

s = s.replace('  int unsigned tb_push_scan = 0;',
              '  int unsigned tb_seq_bad  = 0;    // SCAN AR 地址未按顺序推进（重读/跳读）\n'
              '  int unsigned tb_seq_bad0 = 0;    // 第一个错序样本的低位地址\n'
              '  int unsigned tb_seq_exp0 = 0;    // 期望地址（低位）\n'
              '  logic [63:0] tb_exp_addr = 64\'h0500_0000;\n'
              '  int unsigned tb_push_scan = 0;', 1)

old = "      // ★ 推入侧口径：AR 握手即推一条 ifq 条目，kind = sc_rd_active ? K_SC : rd_kind_q"
new = """      // ★ 2026-10-22：SCAN 的 AR 地址必须严格按顺序推进（base + 已读拍数*32）。
      //   错序 = 重读或跳读 ⇒ 这才是"多读 64 拍"的可能形态（相邻重复/越界都查不到）。
      if (!dut.u_axi_mux.sc_rd_active && (dut.u_axi_mux.rd_kind_q == 3'd1)) begin
        if (dut.m_axi_araddr != tb_exp_addr) begin
          tb_seq_bad <= tb_seq_bad + 1;
          if (tb_seq_bad == 0) begin
            tb_seq_bad0 <= dut.m_axi_araddr[31:0];
            tb_seq_exp0 <= tb_exp_addr[31:0];
          end
        end
        tb_exp_addr <= dut.m_axi_araddr + ((64'(dut.m_axi_arlen) + 64'd1) << 5);
      end
      // ★ 推入侧口径：AR 握手即推一条 ifq 条目，kind = sc_rd_active ? K_SC : rd_kind_q"""
assert old in s
s = s.replace(old, new, 1)

s = s.replace('        $display("[tb] ARC7: push_scan=%0d push_beats=%0d (expect 18750 / 600000)",',
              '        $display("[tb] ARC8: seq_bad=%0d (first: addr=%08x expect=%08x)",\n'
              '                 tb_seq_bad, tb_seq_bad0, tb_seq_exp0);\n'
              '        $display("[tb] ARC7: push_scan=%0d push_beats=%0d (expect 18750 / 600000)",', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('sequence probe inserted')
