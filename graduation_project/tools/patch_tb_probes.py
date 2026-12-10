# 把 TB 探针里对旧 DDR 模型内部信号的引用改成新模型 axi_slv_ram 的对应信号
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

old4 = '''        $display("[tb] probe4: r_active=%b ar_hs_q=%b r_cnt=%0d r_addr=%h | arvalid=%b arready=%b rvalid=%b rready=%b rlast=%b",
                 r_active, ar_hs_q, r_cnt, r_addr, m_arvalid, m_arready, m_rvalid, m_rready, m_rlast);'''
new4 = '''        $display("[tb] probe4: r_active=%b r_cnt=%0d r_addr=%h | arvalid=%b arready=%b rvalid=%b rready=%b rlast=%b",
                 u_ddr.r_active, u_ddr.r_cnt, u_ddr.r_addr, m_arvalid, m_arready, m_rvalid, m_rready, m_rlast);'''

old5 = '''        $display("[tb] probe5: ldr state=%0d row=%0d rbeat=%0d wbeat=%0d rd_hold=%b wr_req=%b | ar_cnt=%0d beat_cnt_tb=%0d",
                 dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.wbeat,
                 dut.u_ldr.rd_hold, dut.u_ldr.wr_req, ar_cnt, beat_cnt_tb);'''
new5 = '''        $display("[tb] probe5: ldr state=%0d row=%0d rbeat=%0d wbeat=%0d rd_hold=%b wr_req=%b | n_ar=%0d n_r=%0d",
                 dut.u_ldr.state, dut.u_ldr.row, dut.u_ldr.rbeat, dut.u_ldr.wbeat,
                 dut.u_ldr.rd_hold, dut.u_ldr.wr_req, u_ddr.n_ar, u_ddr.n_r);'''

old6 = '''        $display("[tb] probe6: recent AR addrs: %h %h %h %h",
                 ar_h_addr[0], ar_h_addr[1], ar_h_addr[2], ar_h_addr[3]);'''
new6 = '''        $display("[tb] probe6: ddr 错误计数=%0d 4KB=%0d WLEN=%0d",
                 u_ddr.err_cnt, u_ddr.pc_4kb, u_ddr.pc_wlen);'''

old12 = '''        $display("[tb] probe12(ddr从设备): pipe=%0d depth=%0d awq_cnt=%0d wcur=%b bq_cnt=%0d w_txn=%0d | awready=%b wready=%b bvalid=%b w_active=%b",
                 int'(wr_pipe_en), wq_depth, awq_cnt, wcur, bq_cnt, w_txn_cnt,
                 m_awready, m_wready, m_bvalid, w_active);'''
new12 = '''        $display("[tb] probe12(ddr从设备): pipe=%0d depth=%0d awq_cnt=%0d wpend=%0d bq_cnt=%0d n_aw=%0d | awready=%b wready=%b bvalid=%b",
                 int'(u_ddr.pipe_en), u_ddr.q_depth, u_ddr.awq_cnt, u_ddr.wpend_cnt,
                 u_ddr.bq_cnt, u_ddr.n_aw, m_awready, m_wready, m_bvalid);'''

for o, n in ((old4, new4), (old5, new5), (old6, new6), (old12, new12)):
    if o not in s:
        print('MISS:', o.split('\n')[0][:60])
    s = s.replace(o, n)

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('changed' if s != orig else 'no change')
