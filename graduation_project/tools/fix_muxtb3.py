# ① 每次读结束后做"必须归零"硬检查（rd_active/rd_rem_q/ifq_cnt）
# ② SC 用例前先等空闲（sc_gnt 需要 ifq_empty）
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ① 在读任务末尾加硬检查
s = s.replace('[mxx] EV   k=%0d/%0d', '[mxx] EV   k=%0d/%0d')
s = s.replace("""    $display("[mxx] EV   k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt, dut.ifq_hkind);""",
"""    $display("[mxx] EV   k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt, dut.ifq_hkind);
    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("EV 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));""")

s = s.replace("""    $display("[mxx] SCAN k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d hbeats=%0d hlast=%b",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt,
             dut.ifq_hkind, dut.ifq_hbeats, dut.ifq_hlast);""",
"""    $display("[mxx] SCAN k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d hbeats=%0d hlast=%b",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt,
             dut.ifq_hkind, dut.ifq_hbeats, dut.ifq_hlast);
    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("SCAN 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));""")

# ② SC 前等空闲
s = s.replace("      sc_do(64'h400,", "      wait_idle();\n      sc_do(64'h400,")
s = s.replace("      sc_do(64'h500,", "      wait_idle();\n      sc_do(64'h500,")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('muxtb v3 fixed' if s != orig else 'no change')
