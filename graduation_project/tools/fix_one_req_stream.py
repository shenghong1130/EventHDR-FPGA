import io, subprocess

# ① 回退我刚才改错的 rd_beats
subprocess.run(['git', 'checkout', '--', 'rtl/rtl/absmax_quant.sv'], check=True)
print('absmax reverted (rd_beats=total_beats 恢复)')

# ② 只保留"一笔大请求"的请求流，关掉每 32 拍的并发小请求
P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()

old = "      else if ((rq_out < 2'd2) && (iss_cnt < total_beats) && !wq_hold"
assert old in s, 'issue branch anchor'
new = ("      // ★ 2026-10-22：这里原本会在 S_IDLE 那笔 300,000 拍大请求之外，再每 32 拍发一笔\n"
       "      //   小请求，两条流同时写 rd_beats/req_hold ⇒ 互相覆盖 ⇒ 多读 128 拍（实测\n"
       "      //   push_beats=600,128 vs 应 600,000）。改为【只用大请求一条流】（mux 负责分段，\n"
       "      //   rd_last 在整笔结束时给出）。iss_cnt 仅保留用于地址推进/统计。\n"
       "      else if (1'b0 && (rq_out < 2'd2) && (iss_cnt < total_beats) && !wq_hold")
s = s.replace(old, new, 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('per-request branch disabled (single request stream)')
