import io

# ---- 1) mux：把 ack 的 assign 移到 rd_active 声明之后 ----
P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8', errors='ignore').read()
bad = ("  // ★ 2026-10-22：受理应答 —— 把\"电平握手\"升级为\"ack 握手\"。\n"
       "  //   ABS 收到 ack 立刻撤 rd_req ⇒ \"已发 AR、数据未回\"的空窗消失 ⇒ 不可能重复受理。\n"
       "  assign scan_rd_ack = (rd_st == R_IDLE) && scan_rd_req && !rd_active;")
if bad in s:
    s = s.replace(bad + '\n', '', 1)
    s = s.replace('  logic        rd_active;',
                  '  logic        rd_active;\n'
                  '  // ★ 受理应答：把"电平握手"升级为"ack 握手"（ABS 收到即撤 rd_req）\n'
                  '  assign scan_rd_ack = (rd_st == R_IDLE) && scan_rd_req && !rd_active;', 1)
    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
    print('mux: assign moved after rd_active decl')
else:
    print('mux: bad block not found (check manually)')

# ---- 2) top：补两个实例的端口连接（4 空格缩进）----
P = 'rtl/rtl/efhi_preprocess_top.sv'
s = io.open(P, encoding='utf-8', errors='ignore').read()
if '.scan_rd_ack(scan_rd_ack)' not in s:
    a = '    .scan_rd_req(scan_rd_req), .scan_rd_addr(scan_rd_addr), .scan_rd_beats(scan_rd_beats),'
    assert a in s
    s = s.replace(a, a + '\n    .scan_rd_ack(scan_rd_ack),', 1)
    print('top: mux inst connected')
if '.rd_ack(scan_rd_ack)' not in s:
    b = '    .rd_req(scan_rd_req), .rd_addr(scan_rd_addr), .rd_beats(scan_rd_beats),'
    assert b in s
    s = s.replace(b, '    .rd_req(scan_rd_req), .rd_addr(scan_rd_addr), .rd_beats(scan_rd_beats), .rd_ack(scan_rd_ack),', 1)
    print('top: absmax inst connected')
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('done')
