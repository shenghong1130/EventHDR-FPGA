# 监控 ifq 的每一次 push：打印 kind/beats/lastreq 以及当时的 rd_rem_q/seg_len
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()

if 'push] wp' in s:
    print('exists'); raise SystemExit

anchor = "  // ---------------- 主口 R 逐拍 trace ----------------"
i = s.find(anchor)
assert i > 0

add = """  // ---------------- ifq push trace ----------------
  logic [3:0] wp_d = 4'd0;
  int unsigned push_n = 0;
  always @(posedge clk) begin
    if (mux_trace && (dut.ifq_wp != wp_d) && push_n < 30) begin
      push_n <= push_n + 1;
      $display("[push] #%0d wp=%0d kind=%0d beats=%0d lastreq=%b | rem=%0d seg_len=%0d rd_st=%0d sc_act=%b",
               push_n, wp_d, dut.ifq_kind[wp_d], dut.ifq_beats[wp_d], dut.ifq_lastreq[wp_d],
               dut.rd_rem_q, dut.seg_len, dut.rd_st, dut.sc_rd_active);
    end
    wp_d <= dut.ifq_wp;
  end

"""
s = s[:i] + add + s[i:]

# trace 窗口扩大：第一个 SCAN 前打开，SC 测试后关闭
s = s.replace("    wait_idle();\n    mux_trace = 1; tr_n = 0;\n    rd_check_scan(64'hF00, 32);\n    mux_trace = 0;",
              "    wait_idle();\n    mux_trace = 1; tr_n = 0;\n    rd_check_scan(64'hF00, 32);")
s = s.replace("    // T6 OUT 写 64 笔（B 延迟 1）", "    mux_trace = 0;\n    // T6 OUT 写 64 笔（B 延迟 1）")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('push trace added')
