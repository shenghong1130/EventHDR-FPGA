import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
L = io.open(P, encoding='utf-8').read().split('\n')

out = []
i = 0
hit = 0
while i < len(L):
    l = L[i]
    # 去掉两处"提前清 rd_active"：
    #  ① "本段就是最后一段 ⇒ 立即清续传标志"
    #  ② 兜底 rd_active && rd_rem_q==0
    if ('rd_active' in l) and ("1'b0" in l) and ('rd_rem_q <=' in l):
        out.append("    // ★ 2026-10-22：这里不再清 rd_active（见下方说明）")
        hit += 1
        i += 1
        continue
    if ('rd_active' in l) and ("1'b0" in l) and ('rd_rem_q == 32' in l or 'rd_rem_q == 32\'d0' in l):
        out.append("    // ★ 2026-10-22：兜底清 rd_active 已删除 —— AR 刚发出时 rd_rem_q 就变 0，")
        out.append("    //   会把 rd_active 立刻清掉，而 ABS 要等第一拍数据才撤 scan_rd_req")
        out.append("    //   ⇒ mux 回 R_IDLE 重复受理同一请求 ⇒ 每遍多发 2 个 AR（+64 拍）")
        out.append("    //   ⇒ 迟到的拍落进下一遍 ⇒ event 输出后移 512 B。现在只在整批交付完成时清。")
        hit += 1
        i += 1
        continue
    out.append(l)
    i += 1

assert hit == 2, 'expected 2 removals, got %d' % hit
io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(out))
print('removed %d early rd_active clears' % hit)
