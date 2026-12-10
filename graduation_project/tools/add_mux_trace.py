# 在 TB 里加逐拍 trace：只看 0xF00 用例，打印 mux 主口 R 握手与 ifq 状态
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()

if 'mux_trace' in s:
    print('exists'); raise SystemExit

anchor = "  // ---------------- 计分板 ----------------"
i = s.find(anchor)
assert i > 0

add = """  // ---------------- 主口 R 逐拍 trace ----------------
  bit          mux_trace = 0;
  int unsigned tr_n = 0;
  always @(posedge clk) begin
    if (mux_trace && dut.m_axi_rvalid && dut.m_axi_rready && tr_n < 40) begin
      tr_n <= tr_n + 1;
      $display("[tr] #%0d rlast=%b ifq=%0d hk=%0d hbeats=%0d hlast=%b arvalid=%b arready=%b rd_st=%0d rem=%0d act=%b",
               tr_n, dut.m_axi_rlast, dut.ifq_cnt, dut.ifq_hkind, dut.ifq_hbeats,
               dut.ifq_hlast, dut.m_axi_arvalid, dut.m_axi_arready, dut.rd_st,
               dut.rd_rem_q, dut.rd_active);
    end
  end

"""
s = s[:i] + add + s[i:]

# 在 0xF00 用例前后开/关 trace
s = s.replace("    wait_idle();\n    rd_check_scan(64'hF00, 32);",
              "    wait_idle();\n    mux_trace = 1; tr_n = 0;\n    rd_check_scan(64'hF00, 32);\n    mux_trace = 0;")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('mux trace added')
