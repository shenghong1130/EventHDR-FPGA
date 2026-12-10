import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
L = io.open(P, encoding='utf-8', errors='ignore').read().split('\n')

BLOCK = """  // ★ 受理应答：把"电平握手"升级为"ack 握手"（ABS 收到即撤 rd_req）。
  //   必须与【受理分支完全同源】：SC(最高) → EV → SCAN 是 if/else 优先级链，
  //   若忽略优先级，SC 抢走受理权时会误发 ack ⇒ ABS 撤 req 而 mux 没受理 ⇒ 请求丢失。
  //   该表达式每次受理只成立 1 拍（受理后 rd_st 立即离开 R_IDLE）⇒ 天然是脉冲。
  wire scan_acc_hit = (ifq_cnt < 4'd4) && (rd_st == R_IDLE)
                      && !(sc_req && !sc_req_seen && !sc_busy && ifq_empty)   // SC 优先
                      && !(ev_rd_req && ev_new_room_ok && ifq_empty)          // EV 次之
                      && scan_rd_req && !rd_active;
  assign scan_rd_ack = scan_acc_hit;""".split('\n')

# 删掉原位置
if BLOCK[0] in L:
    i = L.index(BLOCK[0])
    assert L[i:i + len(BLOCK)] == BLOCK, 'block mismatch'
    del L[i:i + len(BLOCK)]
    print('removed old ack block')
else:
    print('old block not found')

# 插到 rd_ready_ok 之后
anchor = next(j for j, l in enumerate(L) if 'wire rd_ready_ok' in l)
L[anchor + 1:anchor + 1] = [''] + BLOCK
print('inserted after rd_ready_ok (line %d)' % (anchor + 1))

io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
