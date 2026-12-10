# 限流阈值 16 → 2：留 18 余量 > 2 个在途读(64 拍 = 16 组)，避免 push 溢出
import io, re

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
new = re.sub(r"wire  wq_hold  = \(wq_cnt >= 5'd\d+\);.*",
             "wire  wq_hold  = (wq_cnt >= 5'd2);    // 限流读请求（留 18 余量 > 2 个在途读 64 拍 = 16 组）",
             s, count=1)
io.open(P, 'w', encoding='utf-8', newline='').write(new)
print('throttle set to 2' if new != s else 'no change')
for ln in new.splitlines():
    if 'wq_hold ' in ln or 'wq_push' in ln:
        print('   ', ln.strip()[:90])
