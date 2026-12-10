# 写 FIFO 8 → 24（读缓冲 64 拍 = 16 组，必须能全装下），阈值同步放大
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

s = s.replace('localparam int WQ_D = 8;', 'localparam int WQ_D = 24;   // 必须 >= 读缓冲(64 拍)/GRP_BEATS(4) = 16，加 8 余量')
s = s.replace("logic [3:0]        wq_wp = 4'd0, wq_rp = 4'd0, wq_cnt = 4'd0;",
              "logic [4:0]        wq_wp = 5'd0, wq_rp = 5'd0, wq_cnt = 5'd0;")
s = s.replace("wire  wq_empty = (wq_cnt == 4'd0);", "wire  wq_empty = (wq_cnt == 5'd0);")
s = s.replace("wire  wq_hold  = (wq_cnt >= 4'd4);", "wire  wq_hold  = (wq_cnt >= 5'd16);   // 限流读请求")
s = s.replace("wire  wq_hold6 = (wq_cnt >= 4'd6);", "wire  wq_hold6 = (wq_cnt >= 5'd20);")
s = s.replace("wire  wq_push  = grp_now && wr_pending && (wq_cnt < 4'd6);   // 到 6 才拒收（8 深留 2 余量）",
              "wire  wq_push  = grp_now && wr_pending && (wq_cnt < 5'd20);  // 到 20 才拒收（24 深留 4 余量）")
s = s.replace("(wq_wp + 4'd1) % 4'(WQ_D)", "(wq_wp + 5'd1) % 5'(WQ_D)")
s = s.replace("(wq_rp + 4'd1) % 4'(WQ_D)", "(wq_rp + 5'd1) % 5'(WQ_D)")
s = s.replace("wq_cnt <= wq_cnt + (wq_push ? 4'd1 : 4'd0) - (wq_pop ? 4'd1 : 4'd0);",
              "wq_cnt <= wq_cnt + (wq_push ? 5'd1 : 5'd0) - (wq_pop ? 5'd1 : 5'd0);")
s = s.replace("      wq_wp <= 4'd0; wq_rp <= 4'd0; wq_cnt <= 4'd0;",
              "      wq_wp <= 5'd0; wq_rp <= 5'd0; wq_cnt <= 5'd0;")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('wq widened to 24' if s != orig else 'no change')
