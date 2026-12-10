# ① 归零检查改到 wait_idle() 之后（否则检查点早于 AR 发起，是假失败）
# ② SC 超时时打印内部状态，判断是"驱动不对"还是"mux 不给 gnt"
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ① EV：把归零检查挪到 wait_idle 之后
s = s.replace("""    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("EV 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));""",
"""    wait_idle();
    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("EV 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));""")

# ① SCAN
s = s.replace("""    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("SCAN 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));""",
"""    wait_idle();
    chk((dut.rd_active == 1'b0) && (dut.rd_rem_q == 32'd0) && (dut.ifq_cnt == 4'd0),
        $sformatf("SCAN 读后状态归零 (act=%b rem=%0d ifq=%0d)", dut.rd_active, dut.rd_rem_q, dut.ifq_cnt));""")

# ② SC 超时转储
s = s.replace("""    ok = sc_done && (t < 800);""",
"""    ok = sc_done && (t < 800);
    if (!ok)
      $display("[scdbg] gnt=%b done=%b req_seen=%b busy=%b rd_active=%b rd_st=%0d ifq=%0d",
               sc_gnt, sc_done, dut.sc_req_seen, dut.sc_busy, dut.sc_rd_active, dut.rd_st, dut.ifq_cnt);""")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('muxtb v4 fixed' if s != orig else 'no change')
