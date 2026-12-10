# 读完成彻底归零：
#   ① ifq 出队加兜底：本条目只剩 1 拍时也出队（不只靠 m_axi_rlast）
#   ② rd_rem_q 归零时强制清 rd_active（防止残留导致续传/重装载）
import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ① 出队兜底
old1 = """        // 出队：本 burst 最后一拍（所有类目）
        if (m_axi_rlast) begin
          ifq_rp  <= ifq_rp + 4'd1;
          ifq_cnt <= ifq_cnt - 4'd1;
        end"""
new1 = """        // 出队：本**条目**的最后一拍（所有类目）
        //   ★ 兜底：不能只靠 m_axi_rlast（真机/多段场景下可能漏看）⇒ 队首条目只剩
        //     1 拍时同样出队，避免条目永久滞留 ifq（会导致：续传不发 + sc_gnt 永不给）。
        if (m_axi_rlast || (ifq_hbeats == 9'd1)) begin
          ifq_rp  <= ifq_rp + 4'd1;
          ifq_cnt <= ifq_cnt - 4'd1;
        end"""
assert old1 in s, 'pop anchor miss'
s = s.replace(old1, new1)

# ② rd_active 兜底清零
old2 = "      if (!ifq_empty && m_axi_rvalid && m_axi_rready) begin"
new2 = ("      // ★ 兜底：剩余拍数为 0 时不允许 rd_active 残留（残留会触发多余续传/重装载）\n"
        "      if (rd_active && (rd_rem_q == 32'd0)) rd_active <= 1'b0;\n"
        "      if (!ifq_empty && m_axi_rvalid && m_axi_rready) begin")
assert old2 in s, 'act anchor miss'
s = s.replace(old2, new2, 1)

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('ifq pop / rd_active fallback applied' if s != orig else 'no change')
