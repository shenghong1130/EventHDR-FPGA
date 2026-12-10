import io

P = 'rtl/rtl/efhi_preprocess_top.sv'
L = io.open(P, encoding='utf-8', errors='ignore').read().split('\n')

s = next(j for j, x in enumerate(L) if '阶段序号：用于读通路' in x)
# 块 = 注释行 + logic + always_comb begin ... end（到第一个与开始缩进相同的 end）
e = next(j for j in range(s, len(L)) if L[j].strip() == 'end')
blk = L[s:e + 1]
del L[s:e + 1]
print('removed %d lines from %d' % (len(blk), s + 1))

k = next(j for j, x in enumerate(L) if 'axi_master_mux_multi' in x)
L[k:k] = blk + ['']
print('inserted before instance line %d' % (k + 1))

io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
print('ok')
