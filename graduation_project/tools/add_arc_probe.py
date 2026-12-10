import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
L = io.open(P, encoding='utf-8').read().split('\n')

if any('tb_b_scan' in l for l in L):
    print('probes already present')
else:
    # 1) 声明
    decl = [
        '  // ★ 2026-10-22：AXI 读侧"按类目"计数探针（纯 TB，不改 RTL）',
        '  //   板上现象：event 输出整体后移 512 B = 多消费 64 拍 ⇒ 需要知道谁多发了 AR / 谁多收了拍',
        '  int unsigned tb_ar_n   = 0;',
        '  int unsigned tb_b_scan = 0;',
        '  int unsigned tb_b_ev   = 0;',
        '  int unsigned tb_b_aps  = 0;',
    ]
    # 插到 tb_efhi_preprocess 的第一个 always 之前
    idx = None
    for i, l in enumerate(L):
        if l.strip().startswith('always') and 'posedge' in l:
            idx = i
            break
    assert idx is not None, 'always anchor'
    L[idx:idx] = decl + [
        '  always @(posedge dut.clk) begin',
        '    if (dut.m_axi_arvalid && dut.m_axi_arready) tb_ar_n <= tb_ar_n + 1;',
        '    if (dut.scan_rd_valid && dut.scan_rd_ready) tb_b_scan <= tb_b_scan + 1;',
        '    if (dut.ev_rd_valid   && dut.ev_rd_ready)   tb_b_ev   <= tb_b_ev + 1;',
        '    if (dut.aps_rd_valid  && dut.aps_rd_ready)  tb_b_aps  <= tb_b_aps + 1;',
        '  end',
        '',
    ]

    # 2) done 时打印
    for i, l in enumerate(L):
        if 'dbg@done' in l:
            L[i:i] = [
                '        $display("[tb] ARC: ar_n=%0d b_scan=%0d b_ev=%0d b_aps=%0d",',
                '                 tb_ar_n, tb_b_scan, tb_b_ev, tb_b_aps);',
            ]
            break
    io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
    print('probes inserted')
