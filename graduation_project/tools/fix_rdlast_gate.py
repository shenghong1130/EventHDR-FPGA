import io

P = 'rtl/rtl/absmax_quant.sv'
L = io.open(P, encoding='utf-8').read().split('\n')
assert not any('RDLAST_GATE' in l for l in L), 'already patched'

n = 0
for i, l in enumerate(L):
    if l.strip() == 'if (rd_last) state <= S_BROAD;':
        ind = l[:len(l) - len(l.lstrip())]
        L[i] = (ind + '// ★ RDLAST_GATE（2026-10-22）：rd_last 只在"本遍已收满 total_beats"时才认。\n'
                + ind + '//   若 mux 因上下文重载提前给出 last，这里不退遍 ⇒ 剩余拍在扫描遍内被吃掉，\n'
                + ind + '//   不会跨过 S_BROAD 漏进量化遍（板上表现为 event 输出前移 512B）。\n'
                + ind + 'if (rd_last && ((rd_cnt + 32\'d1) >= total_beats)) state <= S_BROAD;')
        n += 1

assert n == 1, 'expected 1 site, got %d' % n
io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
print('rd_last gated by rd_cnt == total_beats')
