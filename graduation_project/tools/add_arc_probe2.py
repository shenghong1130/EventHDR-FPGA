import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
if 'tb_req_scan' in s:
    print('already present')
    raise SystemExit

# 1) 声明
old_decl = '  int unsigned tb_ar_ev = 0, tb_ar_scan = 0, tb_ar_aps = 0;'
assert old_decl in s
s = s.replace(old_decl, old_decl + """
  int unsigned tb_req_scan  = 0;   // ABS 发出的 SCAN 请求数（scan_rd_req 上升沿）
  int unsigned tb_arlen_sum = 0;   // 所有 AR 的 (arlen+1) 之和 = 从机应发出的总拍数
  int unsigned tb_ar_full   = 0;   // arlen==31（整 32 拍）
  int unsigned tb_ar_short  = 0;   // arlen<31（被 4KB 切段）
  reg          tb_req_d     = 0;""", 1)

# 2) 采样逻辑：插在现有 always 的 end 之前
old_always = '    if (dut.aps_rd_valid)  tb_b_aps  <= tb_b_aps + 1;\n  end'
assert old_always in s, 'always anchor'
s = s.replace(old_always, """    if (dut.aps_rd_valid)  tb_b_aps  <= tb_b_aps + 1;
    tb_req_d <= dut.scan_rd_req;
    if (dut.scan_rd_req && !tb_req_d) tb_req_scan <= tb_req_scan + 1;
    if (dut.m_axi_arvalid && dut.m_axi_arready) begin
      tb_arlen_sum <= tb_arlen_sum + 32'(dut.m_axi_arlen) + 32'd1;
      if (dut.m_axi_arlen == 8'd31) tb_ar_full  <= tb_ar_full + 1;
      else                          tb_ar_short <= tb_ar_short + 1;
    end
  end""", 1)

# 3) 打印
old_disp = '"                 tb_ar_n, tb_ar_ev, tb_ar_scan, tb_ar_aps, tb_b_scan, tb_b_ev, tb_b_aps);"'
if old_disp in s:
    s = s.replace(old_disp,
        '"                 tb_ar_n, tb_ar_ev, tb_ar_scan, tb_ar_aps, tb_b_scan, tb_b_ev, tb_b_aps);\n'
        '        $display("[tb] ARC2: req_scan=%0d arlen_sum=%0d ar_full=%0d ar_short=%0d",\n'
        '                 tb_req_scan, tb_arlen_sum, tb_ar_full, tb_ar_short);"', 1)
else:
    # 兜底：直接在 ARC 行后插一条 display
    anchor = '        $display("[tb] ARC:'
    i = s.find(anchor)
    assert i > 0, 'display anchor'
    j = s.find('\n', s.find(';', i)) + 1
    s = s[:j] + ('        $display("[tb] ARC2: req_scan=%0d arlen_sum=%0d ar_full=%0d ar_short=%0d",\n'
                 '                 tb_req_scan, tb_arlen_sum, tb_ar_full, tb_ar_short);\n') + s[j:]

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('ARC2 probes inserted')
