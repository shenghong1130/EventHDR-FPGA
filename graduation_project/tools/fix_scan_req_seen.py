import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
L = io.open(P, encoding='utf-8').read().split('\n')

done = {'decl': False, 'reset': False, 'clear': False, 'accept': False, 'set': False}

out = []
for l in L:
    # ① 声明
    if (not done['decl']) and ('logic        rd_active;' in l):
        out.append(l)
        out.append('  logic        scan_req_seen;      // SCAN 请求"已受理"去重（清除条件：scan_rd_req 掉低）')
        done['decl'] = True
        continue
    # ② 复位
    if (not done['reset']) and ('rd_active' in l) and ("<= 1'b0" in l) and ('reset' not in l):
        out.append(l)
        out.append('      scan_req_seen <= 1\'b0;')
        done['reset'] = True
        continue
    # ③ 清除：插在 case (rd_st) 之前
    if (not done['clear']) and ('case (rd_st)' in l):
        out.append("      // ★ 2026-10-22：SCAN 请求去重。ABS 要等第一拍数据才撤 scan_rd_req，")
        out.append("      //   而 rd_active 会在 AR 发出后就被清（提前清/兜底）⇒ 同一请求会被再次受理")
        out.append("      //   ⇒ 每遍多发 2 个 AR（+64 拍）⇒ 迟到拍在真机上落进下一遍 ⇒ 输出后移 512 B。")
        out.append("      if (!scan_rd_req) scan_req_seen <= 1'b0;")
        out.append(l)
        done['clear'] = True
        continue
    # ④ 受理条件加去重
    if (not done['accept']) and ('scan_rd_req && !rd_active' in l):
        l = l.replace('scan_rd_req && !rd_active', 'scan_rd_req && !scan_req_seen && !rd_active')
        out.append(l)
        done['accept'] = True
        continue
    # ⑤ 受理时置位
    if done['accept'] and (not done['set']) and ('rd_st     <= R_AR;' in l or 'rd_st <= R_AR;' in l):
        out.append(l)
        out.append('            scan_req_seen <= 1\'b1;')
        done['set'] = True
        continue
    out.append(l)

assert all(done.values()), done
io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(out))
print('scan_req_seen added:', done)
