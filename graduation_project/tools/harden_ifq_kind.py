# 加固：ifq 条目的 kind 必须在【接受请求时】锁存，而不是 AR 握手时读全局 rd_kind_q。
#   现状能对，靠的是三条不变式（rd_st 串行 / 新请求需 !rd_active / SC 不动 rd_kind_q），
#   属于"时序巧合"而非结构保证。改为 pending_kind_q 与地址/拍数一起锁存。
import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()
assert 'pending_kind_q' not in s, 'already applied'

# 1) 声明
anchor = '  logic [2:0]  rd_kind_q;'
assert anchor in s, 'decl anchor'
s = s.replace(anchor,
    anchor + '\n  logic [2:0]  pending_kind_q;   // 本笔 AR 的归属（接受请求时锁存，与 rd_kind_q 同步但独立）',
    1)

# 2) 复位
i = s.find('rd_kind_q   <= K_EV;')
assert i > 0, 'reset anchor'
s = s[:i] + 'rd_kind_q   <= K_EV;\n      pending_kind_q <= K_EV;' + s[i + len('rd_kind_q   <= K_EV;'):]

# 3) 三个接受分支同步锁存
for pat in ['rd_kind_q <= K_EV;', 'rd_kind_q     <= K_SCAN;', 'rd_kind_q    <= K_APS;']:
    j = s.find(pat, s.find('R_IDLE: begin'))
    if j > 0:
        indent = ' ' * (len(s[s.rfind('\n', 0, j) + 1:j]))
        s = s[:j + len(pat)] + ('\n' + indent + pat.replace('rd_kind_q ', 'pending_kind_q ').replace('<=', '<= ')).rstrip() + s[j + len(pat):]

# 4) AR 握手时用 pending_kind_q 盖 kind 章
old = 'ifq_kind [ifq_wp] <= sc_rd_active ? K_SC : rd_kind_q;'
assert old in s, 'ifq_kind anchor'
s = s.replace(old, 'ifq_kind [ifq_wp] <= sc_rd_active ? K_SC : pending_kind_q;', 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('pending_kind_q applied | refs =', s.count('pending_kind_q'))
