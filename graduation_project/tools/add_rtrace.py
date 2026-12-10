# 在 mux 独立自测里加 R 拍监视器：打印每次 R 握手时的 ifq_hbeats（期望剩余拍）与从机侧 r_len_q/rcnt
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()

if 'rtrace' in s:
    print('exists')
    raise SystemExit

anchor = "  // ---------------- 主口 R 逐拍 trace ----------------"
assert anchor in s
add = """  // ---------------- R 拍监视（ifq 期望剩余拍 vs 实际到达）----------------
  int unsigned rtrace = 0;
  int unsigned rbeat_n = 0;
  always @(posedge clk) begin
    if (m_rvalid && m_rready) begin
      rbeat_n <= rbeat_n + 1;
      if (rtrace < 60)
        $display("[rt] beat%0d ifq_cnt=%0d hbeats=%0d hkind=%0d awlen_seen=%0d",
                 rbeat_n, dut.ifq_cnt, dut.ifq_hbeats, dut.ifq_hkind, dut.m_axi_arlen);
    end
  end

"""
s = s.replace(anchor, add + anchor, 1)

# 在 SCAN 用例前打开 rtrace
s = s.replace("    wait_idle();\n    mux_trace = 1; tr_n = 0;",
              "    wait_idle();\n    rtrace = 1; rbeat_n = 0;\n    mux_trace = 1; tr_n = 0;")

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('rbeat monitor added')
