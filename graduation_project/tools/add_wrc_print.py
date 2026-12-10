import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
L = io.open(P, encoding='utf-8').read().split('\n')
if any('WRC:' in l for l in L):
    print('already present')
else:
    idx = None
    for i, l in enumerate(L):
        if 'dbg4_state >> 20' in l:
            idx = i
            break
    assert idx is not None, 'anchor not found'
    ins = [
        '        // ★ 结案判据：量化器实际写笔数 / 其中数据全 0 的笔数（仿真应 75000 / 0）',
        '        $display("[tb] WRC: wr_n=%0d wr_zero=%0d",',
        '                 dut.u_absmax_quant.dbg_wr_n, dut.u_absmax_quant.dbg_wr_zero);',
    ]
    L[idx + 1:idx + 1] = ins
    io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
    print('WRC print inserted after line', idx + 1)
