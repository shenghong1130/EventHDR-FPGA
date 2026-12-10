# 在 TB 的 probe12 后追加 probe13：DUT 的写上下文 FIFO 记账
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

anchor = '        $display("[tb] probe12(ddr从设备)'
i = s.find(anchor)
assert i > 0, 'probe12 not found'
# 找到该 $display 语句结尾（以 ');' + 换行 结束）
j = s.find(');', i) + 2
line_end = s.find('\n', j) + 1

add = ('        $display("[tb] probe13(mux写记账): wr_st=%0d wr_fifo_cnt=%0d wr_empty=%b '
       'wr_full=%b | aw_hs=%0d b_hs=%0d c_push=%0d c_pop=%0d orphan=%0d",\n'
       '                 dut.u_axi_mux.wr_st, dut.u_axi_mux.wr_fifo_cnt, dut.u_axi_mux.wr_empty,\n'
       '                 dut.u_axi_mux.wr_full, dut.u_axi_mux.aw_hs, dut.u_axi_mux.b_hs,\n'
       '                 c_push, c_pop, c_orphan);\n')

s = s[:line_end] + add + s[line_end:]
io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probe13 added')
