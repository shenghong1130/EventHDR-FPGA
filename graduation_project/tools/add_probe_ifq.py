# 追加 ifq 探针：定位 LDR 行读"超收 beat / 等不到 rd_last"的在途队列归属问题
import io, re

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

if 'probeIFQ' in s:
    print('already present')
    raise SystemExit

anchor = '        $display("[tb] probe12(ddr从设备)'
i = s.find(anchor)
assert i > 0, 'probe12 not found'
line_end = s.find('\n', s.find(');', i)) + 1

add = (
 '        $display("[tb] probeIFQ: ifq cnt=%0d kind=%0d beats=%0d lastreq=%b | rd_active=%b rem=%0d rd_kind=%0d seg_len=%0d rd_st=%0d",\n'
 '                 dut.u_axi_mux.ifq_cnt, dut.u_axi_mux.ifq_hkind, dut.u_axi_mux.ifq_hbeats,\n'
 '                 dut.u_axi_mux.ifq_hlast, dut.u_axi_mux.rd_active, dut.u_axi_mux.rd_rem_q,\n'
 '                 dut.u_axi_mux.rd_kind_q, dut.u_axi_mux.seg_len, dut.u_axi_mux.rd_st);\n'
 '        $display("[tb] probeLDR: state=%0d row=%0d rbeat=%0d rd_hold=%b | rd_valid=%b rd_last=%b | stride=%0d out_w=%0d",\n'
 '                 dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.rd_hold,\n'
 '                 dut.u_ldr.rd_valid, dut.u_ldr.rd_last, dut.u_ldr.aps_stride, dut.u_ldr.out_w);\n')

s = s[:line_end] + add + s[line_end:]
io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('ifq/ldr probe added')
