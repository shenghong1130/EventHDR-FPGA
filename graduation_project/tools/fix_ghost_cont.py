import io

P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()
assert 'rd_rem_q  <= 32''d0;' not in s, 'already applied'

old = "        if (m_axi_rlast && ifq_hlast && (ifq_cnt == 4'd1)) rd_active <= 1'b0;  // 整批完成"
new = ("        if (m_axi_rlast && ifq_hlast && (ifq_cnt == 4'd1)) begin\n"
       "          rd_active <= 1'b0;\n"
       "          // ★ 2026-10-22：请求已整批交付 ⇒ 剩余拍数必须归零。\n"
       "          //   否则 rd_rem_q 残留非 0，等 ifq 空下来时 L330 的续传分支会【幽灵触发】\n"
       "          //   ⇒ 多发 1 个 AR（kind 仍是 SCAN）⇒ 迟到的 32 拍落进下一遍\n"
       "          //   ⇒ event 输出整体后移 512 B（板上实测 380325 → 380837）。\n"
       "          rd_rem_q  <= 32'd0;\n"
       "        end")

assert old in s, 'anchor miss'
io.open(P, 'w', encoding='utf-8', newline='\n').write(s.replace(old, new, 1))
print('ghost-continuation fix applied')
