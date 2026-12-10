# SC 改"单笔模式"：lo / hi 各一笔 4 字节事务（不再用 2-beat 合并窄写）
#   目的：验证"PS 拒绝 4B 窄写的 2-beat 合并形式"这一假设
#   A/B：把 SC_SINGLE_BEAT 改回 0 即恢复原 2-beat 合并路径
import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()

old = "  wire         sc_2beat_ok = (sc_addr_q[11:0] != 12'hFFC);"
assert old in s, 'sc_2beat_ok anchor miss'

new = """  // ★ 2026-10-21：板上 ERR_AXI（BRESP 非 OKAY 173 次）首错落在 SC 的 4 字节窄写上。
  //   先把 SC 切成"一律单笔"（lo / hi 各一笔 4B 事务），绕开 2-beat 合并窄写。
  //   A/B：SC_SINGLE_BEAT 改 0 即恢复原 2-beat 合并路径。
  localparam bit SC_SINGLE_BEAT = 1'b1;
  wire         sc_2beat_ok = !SC_SINGLE_BEAT && (sc_addr_q[11:0] != 12'hFFC);"""

s = s.replace(old, new, 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('SC single-beat mode enabled')
