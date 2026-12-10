# 追加 probe14：B 队列指针 / 当前周期 / 队首 due，定位"B 永不发"
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

anchor = 'dut.u_axi_mux.wr_full, dut.u_axi_mux.aw_hs, dut.u_axi_mux.b_hs,\n'
i = s.find(anchor)
assert i > 0, 'probe13 not found'
j = s.find('\n', i + len(anchor))
line_end = s.find('\n', j) + 1

add = ('        $display("[tb] probe14(B队列): bq_wp=%0d bq_rp=%0d bq_cnt=%0d cyc=%0d due=%0d bvalid=%b b_lat=%0d",\n'
       '                 u_ddr.bq_wp, u_ddr.bq_rp, u_ddr.bq_cnt, u_ddr.cyc,\n'
       '                 u_ddr.bq_due[u_ddr.bq_rp], m_bvalid, u_ddr.b_lat);\n')

s = s[:line_end] + add + s[line_end:]
io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probe14 added')
