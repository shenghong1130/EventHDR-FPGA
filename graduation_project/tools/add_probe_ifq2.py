# 追加 ifq 细节探针：队首 beats/hlast、rd_rem_q、seg_len、sc_rd_active
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

if 'probeIFQ2' in s:
    print('exists')
    raise SystemExit

anchor = '        $display("[tb] probe15'
i = s.find(anchor)
assert i > 0, 'anchor miss'
en = s.find(';', i) + 1

add = ('\n        $display("[tb] probeIFQ2: ifq_cnt=%0d hkind=%0d hbeats=%0d hlast=%b | rd_rem_q=%0d seg_len=%0d '
       'sc_rd_active=%b rd_active=%b rd_addr_q=%h",\n'
       '                 dut.u_axi_mux.ifq_cnt, dut.u_axi_mux.ifq_hkind, dut.u_axi_mux.ifq_hbeats,\n'
       '                 dut.u_axi_mux.ifq_hlast, dut.u_axi_mux.rd_rem_q, dut.u_axi_mux.seg_len,\n'
       '                 dut.u_axi_mux.sc_rd_active, dut.u_axi_mux.rd_active, dut.u_axi_mux.rd_addr_q);')

s = s[:en] + add + s[en:]
io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probeIFQ2 added')
