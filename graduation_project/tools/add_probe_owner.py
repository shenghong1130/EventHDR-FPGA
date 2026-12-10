# out_owner 队列探针：peak / full 拍数 / push-pop 差值（判泄漏）
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

if 'probeOWNER' in s:
    print('exists')
    raise SystemExit

anchor = '  // ---------------------------------------------------------------- mux 写侧统计'
i = s.find(anchor)
assert i > 0, 'anchor miss'

decl = """  // ---------------------------------------------------------------- out_owner 队列统计
  int unsigned ow_peak = 0, ow_full_cyc = 0, ow_push = 0, ow_pop = 0;
  always @(posedge clk) begin
    if (dut.mux_out_gnt)  ow_push <= ow_push + 1;
    if (dut.mux_out_done) ow_pop  <= ow_pop  + 1;
    // 占用 = (owp - orp) mod 16
    if (((dut.owp - dut.orp) & 4'hF) > ow_peak) ow_peak <= ((dut.owp - dut.orp) & 4'hF);
    if ((((dut.owp - dut.orp) & 4'hF) >= 4'd15) && dut.out_owner_full) ow_full_cyc <= ow_full_cyc + 1;
  end

"""
s = s[:i] + decl + s[i:]

k = s.find('[tb] probeMUXWR:')
assert k > 0, 'probe anchor'
en = s.find(';', k) + 1
s = s[:en] + ('\n        $display("[tb] probeOWNER: push=%0d pop=%0d diff=%0d  peak=%0d  full_cycles=%0d",\n'
              '                 ow_push, ow_pop, ow_push - ow_pop, ow_peak, ow_full_cyc);') + s[en:]

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probeOWNER added')
