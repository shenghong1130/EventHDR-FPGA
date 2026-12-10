# 上板实测（2026-10-21）：rd_cnt 多 64 拍 = 2×RB_REQ ⇒ rq_out 回绕 ⇒ T_SCANQUANT 死锁。
# 根因：mux 的续传分支没检查 rd_rem_q，且 rd_active 只在 (rlast && ifq_hlast && ifq_cnt==1)
#       时清；该条件错过一次就残留 ⇒ 多发一个 AR（+32 拍）。
# 修法：① 续传必须 rd_rem_q != 0；② 发最后一段时（rd_rem_q <= seg_len+1）立即清 rd_active。
import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ① 续传加 rd_rem_q != 0
old1 = "          end else if (rd_active && rd_ready_ok && ifq_empty) begin\n            rd_st     <= R_AR;                             // 继续未完成读的下一段"
new1 = ("          // ★ 必须检查 rd_rem_q：真机上 rd_active 可能因 rlast 判定错过而残留，\n"
        "          //   此时 rd_rem_q 已为 0，若无条件续传就会多发一个 AR（实测 +32 拍/次，累计 +64）。\n"
        "          end else if (rd_active && rd_ready_ok && ifq_empty && (rd_rem_q != 32'd0)) begin\n"
        "            rd_st     <= R_AR;                             // 继续未完成读的下一段")
assert old1 in s, 'cont anchor miss'
s = s.replace(old1, new1)

# ② 发最后一段时立即清 rd_active
old2 = """            if (!sc_rd_active) begin
              rd_addr_q <= rd_addr_q + 64'((32'(seg_len) + 32'd1) * 32'd32);
              rd_rem_q  <= rd_rem_q  - (32'(seg_len) + 32'd1);
            end"""
new2 = """            if (!sc_rd_active) begin
              rd_addr_q <= rd_addr_q + 64'((32'(seg_len) + 32'd1) * 32'd32);
              rd_rem_q  <= rd_rem_q  - (32'(seg_len) + 32'd1);
              // ★ 本段就是最后一段 ⇒ 立即清续传标志，不再依赖 rlast 的时序巧合
              if (rd_rem_q <= (32'(seg_len) + 32'd1)) rd_active <= 1'b0;
            end"""
assert old2 in s, 'clear anchor miss'
s = s.replace(old2, new2)

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('spurious-continuation fix applied' if s != orig else 'no change')
