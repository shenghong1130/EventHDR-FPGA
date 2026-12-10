# mux 写侧探针：AW 握手数 / B 返回数 / wr_fifo 峰值 / 满占拍数
#   正常：aw_hs_n == b_hs_n == 75000；峰值 <=16
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

if 'probeMUXWR' in s:
    print('exists')
    raise SystemExit

anchor = '  // ---------------------------------------------------------------- ABS 写通路统计'
i = s.find(anchor)
assert i > 0, 'anchor miss'

decl = """  // ---------------------------------------------------------------- mux 写侧统计
  int unsigned mux_aw_n = 0, mux_b_n = 0, wf_peak = 0, wf_full_cyc = 0;
  always @(posedge clk) begin
    if (dut.u_axi_mux.aw_hs) mux_aw_n <= mux_aw_n + 1;
    if (dut.u_axi_mux.b_hs)  mux_b_n  <= mux_b_n  + 1;
    if (dut.u_axi_mux.wr_fifo_cnt > wf_peak) wf_peak <= dut.u_axi_mux.wr_fifo_cnt;
    if (dut.u_axi_mux.wr_fifo_cnt >= 6'd16) wf_full_cyc <= wf_full_cyc + 1;
  end

"""
s = s[:i] + decl + s[i:]

k = s.find('[tb] probeABSWR:')
assert k > 0, 'probe anchor'
en = s.find(';', k) + 1
s = s[:en] + ('\n        $display("[tb] probeMUXWR: aw_hs=%0d b_hs=%0d (diff=%0d)  wr_fifo_peak=%0d  full_cycles=%0d",\n'
              '                 mux_aw_n, mux_b_n, mux_aw_n - mux_b_n, wf_peak, wf_full_cyc);') + s[en:]

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probeMUXWR added')
