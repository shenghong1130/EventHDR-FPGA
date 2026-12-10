import io

P = 'rtl/rtl/absmax_quant.sv'
L = io.open(P, encoding='utf-8').read().split('\n')
assert not any('scan_last_seen' in l for l in L), 'already patched'

out = []
i = 0
did = {'decl': False, 'reset': False, 'idle': False, 'scan': False}

while i < len(L):
    l = L[i]

    # ① 声明
    if (not did['decl']) and l.strip() == 'logic        req_hold;':
        ind = l[:len(l) - len(l.lstrip())]
        out.append(ind + 'logic        scan_last_seen;             // 本遍已收满 total_beats')
        out.append(l)
        did['decl'] = True
        i += 1
        continue

    # ② 复位（reset 分支里的 req_hold）
    if (not did['reset']) and ("req_hold   <= 1'b0;" in l):
        out.append(l)
        out.append(l[:len(l) - len(l.lstrip())] + 'scan_last_seen <= 1\'b0;')
        did['reset'] = True
        i += 1
        continue

    # ③ S_IDLE：去掉整遍大请求
    if (not did['idle']) and l.strip() == 'rd_beats <= total_beats;':
        ind = l[:len(l) - len(l.lstrip())]
        out.append(ind + '// ★ 2026-10-22：原来这里发一笔 rd_beats=total_beats(300,000) 的"整遍大请求"，')
        out.append(ind + '//   mux 按 4KB 上限切成 128 拍 AR ⇒ 多读 128 拍（仿真 b_scan=600,128 实测）；')
        out.append(ind + '//   慢 B 下这批拍跨过 S_BROAD 落进量化遍 ⇒ event 输出前移 64 拍 = 512B')
        out.append(ind + '//   （板上实测 380325 → 380837）。改为与后续一致：每笔只请求 RB_REQ 拍。')
        out.append(ind + "rd_beats <= 32'(RB_REQ);")
        did['idle'] = True
        i += 1
        continue

    # ④ S_SCAN：按计数收尾 + 排空（替换 if (rd_last) state <= S_BROAD;）
    if (not did['scan']) and l.strip() == 'if (rd_last) state <= S_BROAD;':
        ind = l[:len(l) - len(l.lstrip())]
        out.append(ind + '// ★ 收尾按【拍数】判，不按 rd_last（每笔 32 拍时 rd_last 每笔都给）')
        out.append(ind + 'if ((rd_cnt + 32\'d1) >= total_beats) scan_last_seen <= 1\'b1;')
        did['scan'] = True
        i += 1
        continue

    out.append(l)
    i += 1

assert all(did.values()), did

# ⑤ 在 S_SCAN 的收尾 end 之后插入"排空后切遍"
s = '\n'.join(out)
L = s.split('\n')
idx = next(i for i, l in enumerate(L) if 'S_SCAN: begin' in l)
# S_SCAN 块内出现 scan_last_seen 后，找紧随其后的 "          end" / "        end"
j = next(i for i, l in enumerate(L) if (i > idx) and ("scan_last_seen <=" in l and 'total_beats' in l))
# 依次找两个 end（闭 if 与闭 S_SCAN）
k = j
ends = 0
while k < len(L):
    if L[k].strip() == 'end':
        ends += 1
        if ends == 2:
            break
    k += 1
ind8 = L[idx][:len(L[idx]) - len(L[idx].lstrip())]
L[k:k] = [
    ind8 + '  // ★ 等在途读全部落地再切遍：最后一批拍若跨过切遍点，会被量化遍当成本遍数据',
    ind8 + '  //   ⇒ event 输出整体前移（板上 380325 → 380837）。',
    ind8 + "  if (scan_last_seen && !rd_pending && (rq_out == 2'd0) && !rd_valid) begin",
    ind8 + '    state <= S_BROAD;',
    ind8 + "    scan_last_seen <= 1'b0;",
    ind8 + '  end',
]

io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
print('applied:', did)
