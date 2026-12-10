# 上板实测（2026-10-21，DBG3=300064 / DBG2.rq_out=2）：
#   多收 64 拍（2 个整请求）⇒ 2 位 rq_out 从 0 回绕到 2 ⇒ 量化器以为还有 2 笔在飞 ⇒
#   T_SCANQUANT 永不结束。修法：饱和扣减（不允许回绕），并在 rd_cnt 超总量时停止累加。
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

old = """            if (((rd_cnt + 32'd1) % 32'(RB_REQ)) == 32'd0) begin
              rd_pending <= 1'b0;
              rq_out     <= rq_out - 2'd1;
            end"""
new = """            if (((rd_cnt + 32'd1) % 32'(RB_REQ)) == 32'd0) begin
              rd_pending <= 1'b0;
              // ★ 饱和扣减：真机可能多到几拍（实测多 64 拍）；2 位 rq_out 一旦回绕成 2
              //   就会让量化器"以为还有 2 笔在飞" ⇒ 永不收尾（板上卡 T_SCANQUANT）。
              if (rq_out != 2'd0) rq_out <= rq_out - 2'd1;
            end"""
assert old in s, 'rq_out anchor miss'
s = s.replace(old, new)

if s != orig:
    io.open(P, 'w', encoding='utf-8', newline='').write(s)
    print('rq_out saturating fix applied')
else:
    print('no change')
