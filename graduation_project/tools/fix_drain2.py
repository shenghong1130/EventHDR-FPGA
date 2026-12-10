import io

P = 'rtl/rtl/absmax_quant.sv'
L = io.open(P, encoding='utf-8').read().split('\n')

# 1) 端口
if 'in_flight' not in '\n'.join(L):
    for i, l in enumerate(L):
        if l.strip() == 'output logic        clip_seen':
            L[i] = l + ',\n  input  logic [31:0] in_flight        // AXI 主口在途事务数（切遍前排水用）'
            break

    # 2) 声明 + 复位
    for i, l in enumerate(L):
        if 'logic        req_hold;' in l:
            indent = l[:len(l) - len(l.lstrip())]
            L.insert(i, indent + 'logic        scan_last_seen;             // 本遍 rd_last 已到（等排水后切遍）')
            break
    for i, l in enumerate(L):
        if l.strip() == "req_hold   <= 1'b0;":
            indent = l[:len(l) - len(l.lstrip())]
            L.insert(i + 1, indent + "scan_last_seen <= 1'b0;")
            break

    # 3) S_SCAN：rd_last 只置标志；排水后切遍
    s = next(i for i, l in enumerate(L) if 'S_SCAN: begin' in l)
    rl = next(i for i, l in enumerate(L) if (i > s) and ('if (rd_last) state <= S_BROAD;' in l))
    ind = L[rl][:len(L[rl]) - len(L[rl].lstrip())]
    L[rl] = ind + "if (rd_last) scan_last_seen <= 1'b1;  // 本遍最后一拍已到"
    # 找 S_SCAN 的收尾 end（与 S_SCAN: begin 同缩进的 end）
    base_ind = L[s][:len(L[s]) - len(L[s].lstrip())]
    e = next(i for i, l in enumerate(L) if (i > rl) and (l.strip() == 'end') and (l[:len(l) - len(l.lstrip())] == base_ind))
    drain = [
        base_ind + '  // ★ 2026-10-22：切遍前排水 —— 等 AXI 主口在途事务归零再进下一遍。',
        base_ind + '  //   mux 可能重复受理同一 scan 请求（ABS 背靠背请求 + rd_active 提前清），',
        base_ind + '  //   多出的 64 拍在慢 B 下会迟到并落进【量化遍】⇒ event 输出后移 512 B',
        base_ind + '  //   （板上实测 380325→380837）。排水后这些拍在本遍内被吃掉，下一遍干净。',
        base_ind + "  if (scan_last_seen && (in_flight == 32'd0)) begin",
        base_ind + '    state <= S_BROAD;',
        base_ind + "    scan_last_seen <= 1'b0;",
        base_ind + '  end',
    ]
    L[e:e] = drain
    io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
    print('absmax: drain added at S_SCAN end (line %d)' % e)
else:
    print('absmax already patched')

# 4) top 接线
P2 = 'rtl/rtl/efhi_preprocess_top.sv'
s2 = io.open(P2, encoding='utf-8').read()
if 'in_flight(mux_outstanding)' not in s2:
    old = '.absmax(absmax_v), .out_bytes(out_bytes_v)'
    assert old in s2, 'top anchor'
    s2 = s2.replace(old, old + ', .in_flight(mux_outstanding)', 1)
    io.open(P2, 'w', encoding='utf-8', newline='\n').write(s2)
    print('top: in_flight wired')
else:
    print('top already wired')
