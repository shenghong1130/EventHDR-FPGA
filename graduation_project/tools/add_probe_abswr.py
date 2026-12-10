# 统计量化器（ABS）的写握手次数与"未授权就组满"的次数
#   正常：event_int8 = 2,400,000 B / 32 B = 75,000 次写
#   若 < 75,000 ⇒ 组满时覆盖了待授权的写（丢写）
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

if 'probeABSWR' in s:
    print('exists')
    raise SystemExit

# 1) 计数器（放在模块级，find 一个安全的插入点：第一个 initial 之前）
anchor = '  // ---------------------------------------------------------------- AXI4-Lite（TB 为发起端）'
i = s.find(anchor)
assert i > 0, 'anchor miss'
decl = """  // ---------------------------------------------------------------- ABS 写通路统计
  int unsigned abs_wr_n   = 0;      // abs_wr_req && abs_wr_gnt 次数（应为 75000）
  int unsigned abs_ovw_n  = 0;      // 组满时 wr_pending 仍为 1 的次数（覆盖丢写）
  always @(posedge clk) begin
    if (dut.abs_wr_req && dut.abs_wr_gnt) abs_wr_n <= abs_wr_n + 1;
    // 组满的同一拍上一笔仍未授权（= 覆盖丢写的直接证据）
    if (dut.u_absmax_quant.q_vld && (dut.u_absmax_quant.sub_beat == 3'd3)
        && dut.u_absmax_quant.wr_pending) abs_ovw_n <= abs_ovw_n + 1;
  end

"""
s = s[:i] + decl + s[i:]

# 2) done 处打印
mark = '[tb] dbg@done:'
k = s.find(mark)
assert k > 0, 'done probe miss'
en = s.find(';', k) + 1
s = s[:en] + ('\n        $display("[tb] probeABSWR: abs_wr_n=%0d (expect 75000)  overwrite_now=%0d",\n'
              '                 abs_wr_n, abs_ovw_n);') + s[en:]

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probeABSWR added')
