# 占空比探针：区分"产写慢"与"授权慢"
#   req_cyc  : abs_wr_req 为 1 的拍数
#   gnt_cyc  : mux_out_gnt 为 1 的拍数
#   both_cyc : 同拍 req&gnt
#   req_rise : req 上升沿 = 实际产出的写组数
import io

P = 'rtl/tb/tb_efhi_preprocess.sv'
s = io.open(P, encoding='utf-8').read()

if 'probeDUTY' in s:
    print('exists')
    raise SystemExit

anchor = '  // ---------------------------------------------------------------- out_owner 队列统计'
i = s.find(anchor)
assert i > 0, 'anchor miss'

decl = """  // ---------------------------------------------------------------- 产写/授权占空比
  logic abs_req_d = 1'b0;
  int unsigned req_cyc = 0, gnt_cyc = 0, both_cyc = 0, req_rise = 0;
  always @(posedge clk) begin
    if (dut.abs_wr_req) req_cyc <= req_cyc + 1;
    if (dut.mux_out_gnt) gnt_cyc <= gnt_cyc + 1;
    if (dut.abs_wr_req && dut.mux_out_gnt) both_cyc <= both_cyc + 1;
    if (dut.abs_wr_req && !abs_req_d) req_rise <= req_rise + 1;
    abs_req_d <= dut.abs_wr_req;
  end

"""
s = s[:i] + decl + s[i:]

k = s.find('[tb] probeOWNER:')
assert k > 0, 'probe anchor'
en = s.find(';', k) + 1
s = s[:en] + ('\n        $display("[tb] probeDUTY: req_cyc=%0d gnt_cyc=%0d both=%0d req_rise=%0d (groups expect 75000)",\n'
              '                 req_cyc, gnt_cyc, both_cyc, req_rise);') + s[en:]

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('probeDUTY added')
