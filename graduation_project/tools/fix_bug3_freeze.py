# 在写 FIFO 将满（>=6/8）时冻结消费（不丢组、不错拍）
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 1) 增加 wq_hold6 阈值线
if 'wq_hold6' not in s:
    a = "wire  wq_hold  = (wq_cnt >= 4'd4);"
    assert a in s, 'hold anchor'
    s = s.replace(a, a + "\n  wire  wq_hold6 = (wq_cnt >= 4'd6);   // 冻结消费阈值（8 深留 2 余量吸收在飞拍）")

# 2) 冻结消费
old = """          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - ((rb_cnt != 4'd0) ? 4'd1 : 4'd0);
          if (rb_cnt != 4'd0) begin"""
new = """          // ★ 写 FIFO 将满（>=6/8）时冻结消费：在飞 <=3 拍最多再凑满 1 组 ⇒ 不溢出、不丢组
          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - (((rb_cnt != 4'd0) && !wq_hold6) ? 4'd1 : 4'd0);
          if ((rb_cnt != 4'd0) && !wq_hold6) begin"""
assert old in s, 'rb anchor'
s = s.replace(old, new)

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('freeze-consume applied' if s != orig else 'no change')
