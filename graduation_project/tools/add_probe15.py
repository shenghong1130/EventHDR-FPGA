# 追加 probe15：arready 的四个条件分项，定位"AR 握手不出去"
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

anchor = '                 u_ddr.bq_due[u_ddr.bq_rp], m_bvalid, u_ddr.b_lat);\n'
i = s.find(anchor)
assert i > 0, 'probe14 not found'
line_end = i + len(anchor)

add = ('        $display("[tb] probe15(arready): arready=%b arvalid=%b | r_active=%b r_wait=%0d '
       'arq_cnt=%0d ar_pend=%b ar_gap_r=%b r_cnt=%0d r_addr=%h",\n'
       '                 m_arready, m_arvalid, u_ddr.r_active, u_ddr.r_wait,\n'
       '                 u_ddr.arq_cnt, u_ddr.ar_pend, u_ddr.ar_gap_r, u_ddr.r_cnt, u_ddr.r_addr);\n')

s = s[:line_end] + add + s[line_end:]
io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probe15 added')
