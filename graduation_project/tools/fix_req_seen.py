# 给 SCAN/APS 加 req_seen 保护：同一次请求保持期间只能被接受一次
#   （否则请求完成那拍 rd_active=0 而客户端尚未撤 req ⇒ 被重复接受 ⇒ 多推一笔 AR）
import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 1) 声明
a = "  logic        out_req_seen;"
assert a in s, 'decl anchor'
s = s.replace(a, a + "\n  logic        scan_req_seen, aps_req_seen;   // 同一请求保持期间只接受一次", 1)

# 2) 复位
a2 = "      sc_req_seen <= 1'b0;"
assert a2 in s, 'reset anchor'
s = s.replace(a2, a2 + "\n      scan_req_seen <= 1'b0;\n      aps_req_seen  <= 1'b0;", 1)

# 3) 撤销时清标志（放在 sc_req_seen 的清除逻辑旁）
a3 = "      if (!sc_req) sc_req_seen <= 1'b0;"
assert a3 in s, 'clear anchor'
s = s.replace(a3, a3 + "\n      if (!scan_rd_req) scan_req_seen <= 1'b0;\n      if (!aps_rd_req)  aps_req_seen  <= 1'b0;", 1)

# 4) 接受条件加 !seen，并在接受时置位
old4 = """          end else if (scan_rd_req && !rd_active) begin   // 新请求必须在上一笔完全结束后（否则会重复装载/多发 AR）"""
new4 = """          end else if (scan_rd_req && !rd_active && !scan_req_seen) begin   // 同一次请求只接受一次"""
assert old4 in s, 'scan accept anchor'
s = s.replace(old4, new4)

old5 = """          end else if (aps_rd_req && ifq_empty) begin"""
new5 = """          end else if (aps_rd_req && ifq_empty && !aps_req_seen) begin"""
assert old5 in s, 'aps accept anchor'
s = s.replace(old5, new5)

# 置位：在各自分支体内的赋值里加
s = s.replace("""            rd_addr_q <= scan_rd_addr;
            rd_rem_q  <= scan_rd_beats;
            rd_kind_q <= K_SCAN;""",
"""            rd_addr_q     <= scan_rd_addr;
            rd_rem_q      <= scan_rd_beats;
            rd_kind_q     <= K_SCAN;
            scan_req_seen <= 1'b1;""")
s = s.replace("""            rd_addr_q <= aps_rd_addr;
            rd_rem_q  <= 32'((32'(aps_rd_bytes) + 32'(BEAT_BYTES) - 32'd1) / 32'(BEAT_BYTES));
            rd_kind_q <= K_APS;""",
"""            rd_addr_q    <= aps_rd_addr;
            rd_rem_q     <= 32'((32'(aps_rd_bytes) + 32'(BEAT_BYTES) - 32'd1) / 32'(BEAT_BYTES));
            rd_kind_q    <= K_APS;
            aps_req_seen <= 1'b1;""")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('req_seen guard applied' if s != orig else 'no change')
