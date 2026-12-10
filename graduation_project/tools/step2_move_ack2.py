import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
L = io.open(P, encoding='utf-8', errors='ignore').read().split('\n')

s = next(j for j, l in enumerate(L) if 'win scan_acc_hit' in l.replace('wire', 'win'))
e = next(j for j in range(s, len(L)) if 'assign scan_rd_ack' in L[j])
blk = L[s:e + 1]
del L[s:e + 1]
print('removed block: lines %d..%d' % (s + 1, e + 1))

# 找到 sc_busy 的声明/赋值行，插到其后
cands = [j for j, l in enumerate(L) if 'sc_busy' in l and ('wire' in l or 'logic' in l or 'assign' in l)]
assert cands, 'sc_busy decl not found'
k = cands[0]
L[k + 1:k + 1] = [''] + blk
print('inserted after line %d: %s' % (k + 1, L[k].strip()[:70]))

io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
