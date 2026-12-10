import io

P = 'rtl/rtl/efhi_preprocess_top.sv'
L = io.open(P, encoding='utf-8').read().split('\n')
assert not any('ev_fired_q' in l for l in L), 'already patched'

out = []
i = 0
did = {'decl': False, 'logic': False, 'wire': False}

while i < len(L):
    l = L[i]

    # ① 声明
    if (not did['decl']) and ('logic ev_done_w, ev_done_r;' in l):
        out.append(l)
        out.append('  logic ev_fired_q, ev_start_q;          // 本窗已启动过扫描（防重复 start）')
        did['decl'] = True
        i += 1
        continue

    # ② 时序：set on ev_done，clear on T_DRAIN（窗口排空）
    if (not did['logic']) and ('ev_done_r <= ev_done_w;' in l):
        out.append(l)
        out.append('  // ★ 2026-10-22：ev_done 会因为 mux_outstanding 回落而【二次脉冲】⇒ ABS 被重复启动')
        out.append('  //   ⇒ 第二遍扫描从 scratch_base 再读，其 K_SCAN 拍污染量化遍 ⇒ event 输出后移 512B')
        out.append('  //   （仿真：scan_entries=2、多读 128 拍；板上：位移 64 拍）。窗内只允许启动一次。')
        out.append('  else if (tstate == T_DRAIN) ev_fired_q <= 1\'b0;')
        out.append('  else if (ev_start_q)        ev_fired_q <= 1\'b1;')
        did['logic'] = True
        i += 1
        continue

    # ③ 脉冲门控
    if (not did['wire']) and ('assign ev_done    = ev_done_w & ~ev_done_r;' in l):
        out.append("  assign ev_start_q  = ev_done_w & ~ev_done_r & ~ev_fired_q;   // 窗内一次")
        out.append('  assign ev_done     = ev_start_q;                              // 顶层阶段推进仍用一次脉冲')
        did['wire'] = True
        i += 1
        continue

    out.append(l)
    i += 1

assert all(did.values()), did
io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(out))
print('ev_done one-shot applied:', did)
