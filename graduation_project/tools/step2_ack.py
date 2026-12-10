import io

def rw(p, fn):
    s = io.open(p, encoding='utf-8', errors='ignore').read()
    s2 = fn(s)
    io.open(p, 'w', encoding='utf-8', newline='\n').write(s2)

# ---------- 1) mux multi：新增受理应答 ----------
def mux(s):
    assert 'scan_rd_ack' not in s, 'mux already patched'
    s = s.replace('  input  logic              scan_rd_req,',
                  '  input  logic              scan_rd_req,\n'
                  '  output logic              scan_rd_ack,   // ★ 受理应答（1 拍脉冲）：告诉 ABS"这笔已收下"', 1)
    s = s.replace('  rd_st_e rd_st;',
                  '  rd_st_e rd_st;\n'
                  '  // ★ 2026-10-22：受理应答 —— 把"电平握手"升级为"ack 握手"。\n'
                  '  //   ABS 收到 ack 立刻撤 rd_req ⇒ "已发 AR、数据未回"的空窗消失 ⇒ 不可能重复受理。\n'
                  '  assign scan_rd_ack = (rd_st == R_IDLE) && scan_rd_req && !rd_active;', 1)
    return s

# ---------- 2) ABS：新增 rd_ack 输入，收到就撤 req ----------
def absq(s):
    assert 'rd_ack' not in s, 'absmax already patched'
    s = s.replace('  input  logic        rd_last,',
                  '  input  logic        rd_last,\n'
                  '  input  logic        rd_ack,          // ★ mux 已受理本笔请求（1 拍脉冲）', 1)
    s = s.replace('      case (state)',
                  '      // ★ 收到受理应答立即撤请求（不必等第一拍数据）⇒ 消除重复受理窗口\n'
                  '      if (rd_ack) req_hold <= 1\'b0;\n\n'
                  '      case (state)', 1)
    return s

# ---------- 3) top：连线 ----------
def top(s):
    assert 'scan_rd_ack' not in s, 'top already patched'
    s = s.replace('  logic        scan_rd_req, scan_rd_valid, scan_rd_last;',
                  '  logic        scan_rd_req, scan_rd_valid, scan_rd_last, scan_rd_ack;', 1)
    # mux 实例（multi 分支）—— 紧跟 scan_rd_beats 之后加
    s = s.replace('        .scan_rd_req(scan_rd_req), .scan_rd_addr(scan_rd_addr), .scan_rd_beats(scan_rd_beats),',
                  '        .scan_rd_req(scan_rd_req), .scan_rd_addr(scan_rd_addr), .scan_rd_beats(scan_rd_beats),\n'
                  '        .scan_rd_ack(scan_rd_ack),', 1)
    # ABS 实例
    s = s.replace('        .rd_req(scan_rd_req), .rd_addr(scan_rd_addr), .rd_beats(scan_rd_beats),',
                  '        .rd_req(scan_rd_req), .rd_addr(scan_rd_addr), .rd_beats(scan_rd_beats), .rd_ack(scan_rd_ack),', 1)
    return s

# ---------- 4) 回退串行 mux：加空端口（保持旧行为）----------
def muxser(s):
    if 'scan_rd_ack' in s:
        return s
    # 找 scan_rd_req 的端口声明
    for pat in ['  input  logic              scan_rd_req,', '  input  logic         scan_rd_req,', 'input logic scan_rd_req']:
        if pat in s:
            s = s.replace(pat, pat + '\n  output logic scan_rd_ack,   // 保持旧行为：恒 0（不使用）', 1)
            s = s.replace('endmodule', '  assign scan_rd_ack = 1\'b0;   // 串行基线不实现 ack（保持原行为）\nendmodule', 1)
            return s
    print('!! fallback mux: scan_rd_req port not found (skip)')
    return s

rw('rtl/rtl/axi_master_mux_multi.sv', mux)
rw('rtl/rtl/absmax_quant.sv', absq)
rw('rtl/rtl/efhi_preprocess_top.sv', top)
rw('rtl/rtl/axi_master_mux.sv', muxser)
print('step2 (ack handshake) applied')
