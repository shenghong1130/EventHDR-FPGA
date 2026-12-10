# 在 TB 超时探针里加一行 dbg2（与板上 0x0B4 同源），用于判断仿真是否也出现 rq_out 泄漏
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

if 'probeDBG2' in s:
    print('exists')
    raise SystemExit

anchor = '        $display("[tb] probeIFQ:'
i = s.find(anchor)
assert i > 0, 'anchor miss'

add = (
'        $display("[tb] probeDBG2: dbg0=%h dbg2=%h | abs.state=%0d rq_out=%0d rd_cnt_l=%0d wr_cnt_l=%0d rb_cnt=%0d",\n'
'                 dut.dbg_state, dut.dbg2_state,\n'
'                 (dut.dbg2_state & 32\'h7), ((dut.dbg2_state >> 20) & 32\'h3),\n'
'                 ((dut.dbg2_state >> 12) & 32\'hF), ((dut.dbg2_state >> 16) & 32\'hF),\n'
'                 ((dut.dbg2_state >> 24) & 32\'hF));\n')

s = s[:i] + add + s[i:]
io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probeDBG2 added')
