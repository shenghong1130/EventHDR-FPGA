import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
L = io.open(P, encoding='utf-8').read().split('\n')
n = 0
for i, l in enumerate(L):
    # EV 受理：不得抢占在飞请求的读上下文
    if ('ev_rd_req && ev_new_room_ok && ifq_empty' in l) and ('!rd_active' not in l):
        L[i] = l.replace('ev_rd_req && ev_new_room_ok && ifq_empty',
                         'ev_rd_req && ev_new_room_ok && ifq_empty && !rd_active')
        n += 1
    # APS 受理：同上
    if ('aps_rd_req && ifq_empty' in l) and ('!rd_active' not in l):
        L[i] = l.replace('aps_rd_req && ifq_empty',
                         'aps_rd_req && ifq_empty && !rd_active')
        n += 1

assert n == 2, 'expected 2 sites, got %d' % n
io.open(P, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
print('no-hijack guards added:', n)
