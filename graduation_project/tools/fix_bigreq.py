import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
assert 'scan_last_seen' not in s, 'already patched'

# ① 声明
s = s.replace('  logic        req_hold;',
              '  logic        scan_last_seen;             // 本遍已收满 total_beats（按计数收尾）\n'
              '  logic        req_hold;', 1)

# ② 复位
s = s.replace("      req_hold   <= 1'b0;", "      req_hold   <= 1'b0;\n      scan_last_seen <= 1'b0;", 1)

# ③ S_IDLE 不再发"整遍大请求"（这是多读 128 拍的根源）
old_idle = '          rd_beats <= total_beats;'
assert old_idle in s
s = s.replace(old_idle,
              '          // ★ 2026-10-22：这里原来发一笔 rd_beats=total_beats(300,000) 的"整遍大请求"，\n'
              '          //   mux 按 4KB 上限切成 128 拍 AR ⇒ 多读 128 拍（仿真 b_scan=600,128 实测）\n'
              '          //   ⇒ 这批拍在真机慢 B 下跨过 S_BROAD 落进量化遍 ⇒ event 输出前移 64 拍 = 512B\n'
              '          //   （板上 380325 → 380837）。改为与后续一致：每笔只请求 RB_REQ 拍。\n'
              '          rd_beats <= 32\'(RB_REQ);', 1)

# ④ S_SCAN 改为"按计数收尾 + 排空"，不再依赖 rd_last（拆成小请求后 rd_last 会提前）
old_scan = """    S_SCAN: begin
      if (rd_valid) begin
        req_hold <= 1'b0;                     // 请求已开始
        if (scan_max > m_reg) m_reg <= scan_max;
        rd_cnt <= rd_cnt + 32'd1;
        if (rd_last) state <= S_BROAD;
      end
    end"""
new_scan = """    S_SCAN: begin
      if (rd_valid) begin
        req_hold <= 1'b0;                     // 请求已开始
        if (!scan_last_seen && (scan_max > m_reg)) m_reg <= scan_max;
        rd_cnt <= rd_cnt + 32'd1;
        // ★ 收尾按【拍数】判，不按 rd_last：每笔请求只有 32 拍，rd_last 每笔都会给。
        //   再等"在途读全部落地"，防止最后一批拍跨过切遍点落进量化遍。
        if ((rd_cnt + 32'd1) >= total_beats) scan_last_seen <= 1'b1;
      end
      if (scan_last_seen && !rd_pending && (rq_out == 2'd0) && !rd_valid) begin
        state <= S_BROAD;
        scan_last_seen <= 1'b0;
      end
    end"""
assert old_scan in s, 'S_SCAN anchor'
s = s.replace(old_scan, new_scan, 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('fix applied: no big request + count-based scan end')
