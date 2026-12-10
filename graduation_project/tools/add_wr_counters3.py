import io

def edit(path, rules):
    L = io.open(path, encoding='utf-8').read().split('\n')
    for marker, action, payload in rules:
        hit = -1
        for i, l in enumerate(L):
            if marker in l:
                hit = i
                break
        assert hit >= 0, (path, marker)
        if action == 'after':
            ind = L[hit][:len(L[hit]) - len(L[hit].lstrip())]
            L.insert(hit + 1, ind + payload)
        elif action == 'inline_after':
            L[hit] = L[hit].replace(payload[0], payload[0] + payload[1], 1)
        elif action == 'inline_before_close':
            L[hit] = L[hit].replace(payload[0], payload[1] + payload[0], 1)
    io.open(path, 'w', encoding='utf-8', newline='\n').write('\n'.join(L))
    print('patched', path)

T = 'rtl/rtl/efhi_preprocess_top.sv'
s = io.open(T, encoding='utf-8').read()
assert 'dbg9_state' not in s
edit(T, [
    ('logic [31:0] dbg7_state;', 'after', 'logic [31:0] dbg9_state, dbgA_state;   // 0x0F4 abs_wr_n / 0x0F8 abs_wr_zero'),
    ('.out_bytes(out_bytes_v)', 'inline_after', ('.out_bytes(out_bytes_v)', ', .dbg_wr_n(dbg9_state), .dbg_wr_zero(dbgA_state)')),
    ('.dbg7_state(dbg7_state)', 'inline_before_close', ('.dbg7_state(dbg7_state)', '.dbg9_state(dbg9_state), .dbgA_state(dbgA_state), ')),
])

C = 'rtl/rtl/ctrl_regs_axi_lite.sv'
s = io.open(C, encoding='utf-8').read()
assert 'dbg9_state' not in s
edit(C, [
    ('input  logic [31:0] dbg7_state', 'after', 'input  logic [31:0] dbg9_state,          // 0x0F4 abs_wr_n\n  input  logic [31:0] dbgA_state,          // 0x0F8 abs_wr_zero'),
    ("12'h0CC:", 'after', "12'h0F4:                 s_axi_rdata <= dbg9_state;        // abs_wr_n\n12'h0F8:                 s_axi_rdata <= dbgA_state;        // abs_wr_zero"),
])
