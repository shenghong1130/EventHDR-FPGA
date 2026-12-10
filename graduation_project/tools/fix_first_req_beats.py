import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()

old = '          rd_beats <= total_beats;'
assert old in s, 'anchor miss'

new = ('          // ★ 2026-10-22：第一笔请求也必须用 RB_REQ（32 拍），不能用 total_beats。\n'
       '          //   原来写 total_beats(300,000) ⇒ mux 按 4KB 上限切成 128 拍 AR ⇒ 多读 128 拍\n'
       '          //   （实测 push_beats=600,128 vs 应 600,000）；这批"多余拍"在真机上跨遍迟到，\n'
       '          //   落进量化遍 ⇒ event 输出后移 512 B（板上 380325 → 380837）。\n'
       '          rd_beats <= 32\'(RB_REQ);')

s = s.replace(old, new, 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('first request beats -> RB_REQ (32)')
