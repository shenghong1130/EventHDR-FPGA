# req_seen v2：清除条件改为"请求完全静默"（不能用 !req —— 背靠背请求会死锁）
import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 声明（提前到 sc_rd_active 旁边，避免前向引用）
a = "  logic              sc_rd_active;      // SC 读进行中（提前声明：ev_en 需排除 SC 读）"
assert a in s, 'decl anchor'
if 'scan_req_seen' not in s:
    s = s.replace(a, a + "\n  logic              scan_req_seen, aps_req_seen;   // 同一请求只接受一次", 1)

# 复位
b = "      sc_req_seen <= 1'b0;"
assert b in s, 'reset anchor'
if 'scan_req_seen <= 1\'b0;' not in s.split('end else begin')[0]:
    s = s.replace(b, b + "\n      scan_req_seen <= 1'b0;\n      aps_req_seen  <= 1'b0;", 1)

# 清除：请求完全静默时清（而不是 !req）
c = "      if (!sc_req) sc_req_seen <= 1'b0;"
assert c in s, 'clear anchor'
if 'if (scan_req_seen && !rd_active' not in s:
    s = s.replace(c, c +
      "\n      // ★ 静默条件清 req_seen（若用 !req，客户端背靠背发请求时会永久卡死）\n"
      "      if (scan_req_seen && !rd_active && (rd_rem_q == 32'd0) && ifq_empty) scan_req_seen <= 1'b0;\n"
      "      if (aps_req_seen  && !rd_active && (rd_rem_q == 32'd0) && ifq_empty) aps_req_seen  <= 1'b0;", 1)

# 接受条件 + 置位
s = s.replace("end else if (scan_rd_req && !rd_active) begin   // 新请求必须在上一笔完全结束后（否则会重复装载/多发 AR）",
              "end else if (scan_rd_req && !rd_active && !scan_req_seen) begin   // 同一请求只接受一次")
s = s.replace("""            rd_addr_q <= scan_rd_addr;
            rd_rem_q  <= scan_rd_beats;
            rd_kind_q <= K_SCAN;""",
"""            rd_addr_q     <= scan_rd_addr;
            rd_rem_q      <= scan_rd_beats;
            rd_kind_q     <= K_SCAN;
            scan_req_seen <= 1'b1;""")
s = s.replace("end else if (aps_rd_req && ifq_empty) begin",
              "end else if (aps_rd_req && ifq_empty && !aps_req_seen) begin")
s = s.replace("""            rd_addr_q <= aps_rd_addr;
            rd_rem_q  <= 32'((32'(aps_rd_bytes) + 32'(BEAT_BYTES) - 32'd1) / 32'(BEAT_BYTES));
            rd_kind_q <= K_APS;""",
"""            rd_addr_q    <= aps_rd_addr;
            rd_rem_q     <= 32'((32'(aps_rd_bytes) + 32'(BEAT_BYTES) - 32'd1) / 32'(BEAT_BYTES));
            rd_kind_q    <= K_APS;
            aps_req_seen <= 1'b1;""")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('req_seen v2 applied' if s != orig else 'no change')
