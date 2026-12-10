import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
L = io.open(P, encoding='utf-8').read().split('\n')

out = []
i = 0
done = False
while i < len(L):
    l = L[i]
    if (not done) and ('rd_active' in l) and ("1'b0" in l) and ('rd_rem_q <=' in l):
        out.append("    // ★ 方案 A（2026-10-22）：不在\"最后一段已发出\"时清 rd_active ——")
        out.append("    //   ABS 要等第一拍数据才撤 scan_rd_req；此处清掉后 mux 回到 R_IDLE 会")
        out.append("    //   再受理【同一个请求】⇒ 多发 1 个 AR ⇒ 迟到的 64 拍在真机上落进下一遍")
        out.append("    //   ⇒ event 输出整体后移 512 B（板上实测 380325 → 380837）。")
        done = True
        i += 1
        continue
    out.append(l)
    i += 1

assert done, 'target line not found'
io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(out))
print('option A applied: early rd_active clear removed')
