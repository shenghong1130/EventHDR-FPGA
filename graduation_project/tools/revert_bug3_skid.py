# 回退 bug3 skid 补丁（它未修好 bug3，且导致 rb_cnt 综合后 "cannot be timed"）
# 目标：恢复 buildP 等价的 absmax_quant（无 skid / 无冻结），保留 dbg2（在 top/ctrl 里，不在本文件）
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 1) 去掉 skid 声明与注释块
decl_start = "  // ★ 上板/慢 B（B>=100 拍）实测（2026-10-21）"
decl_end   = "  logic [DATA_W-1:0] skid_data = '0;"
i = s.find(decl_start)
if i >= 0:
    j = s.find(decl_end, i)
    s = s[:i] + s[j + len(decl_end):].lstrip('\n')
    s = s[:i] + ("\n" if not s[:i].endswith("\n") else "") + s[i:]

# 2) 去掉 grp_now / grp_addr_now / grp_data_now
g_start = "\n  // 本拍是否有\"组满\"发生（与消费块同条件）；gnt 同拍时用它把新组直接装进 cur"
g_end   = "  wire [DATA_W-1:0] grp_data_now = { q_bytes, out_word[DATA_W-65:0] };"
i = s.find(g_start)
if i >= 0:
    j = s.find(g_end, i)
    s = s[:i] + s[j + len(g_end):]

# 3) 去掉复位里的 skid_v 清零
s = s.replace("\n      skid_v     <= 1'b0;", "")

# 4) 组满：恢复无条件写
old_grp = """            if (sub_beat == 3'(GRP_BEATS-1)) begin
              // 组满：发 1 个 256-bit 写（数据 = 先前攒的 24B + 本拍 8B）
              if (!wr_pending) begin
                wr_req     <= 1'b1;
                wr_addr    <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
                wr_data    <= { q_bytes, out_word[DATA_W-65:0] };
                wr_strb    <= {(DATA_W/8){1'b1}};
                wr_pending <= 1'b1;
              end else if (wr_gnt) begin
                // 同拍 gnt ⇒ cur 立刻空出，本组由下面 gnt 分支直接装入 cur
              end else if (!skid_v) begin
                skid_v    <= 1'b1;
                skid_addr <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
                skid_data <= { q_bytes, out_word[DATA_W-65:0] };
              end
              sub_beat   <= 3'd0;
              wr_cnt     <= wr_cnt + 32'd1;"""
new_grp = """            if (sub_beat == 3'(GRP_BEATS-1)) begin
              // 组满：发 1 个 256-bit 写（数据 = 先前攒的 24B + 本拍 8B）
              wr_req     <= 1'b1;
              wr_addr    <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
              wr_data    <= { q_bytes, out_word[DATA_W-65:0] };
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              sub_beat   <= 3'd0;
              wr_cnt     <= wr_cnt + 32'd1;"""
if old_grp in s:
    s = s.replace(old_grp, new_grp)

# 5) gnt：恢复简单清 0（两处）
old_gnt = """          if (wr_gnt) begin
            if (skid_v) begin                    // skid 有存货 → 搬到 cur（请求保持有效）
              wr_req     <= 1'b1;
              wr_addr    <= skid_addr;
              wr_data    <= skid_data;
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              skid_v     <= 1'b0;
            end else if (grp_now) begin          // 本拍刚好组满 → 直接进 cur，避免搁浅
              wr_req     <= 1'b1;
              wr_addr    <= grp_addr_now;
              wr_data    <= grp_data_now;
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
            end else begin
              wr_req     <= 1'b0;
              wr_pending <= 1'b0;
            end
          end"""
new_gnt = """          if (wr_gnt) begin
            wr_req     <= 1'b0;
            wr_pending <= 1'b0;
          end"""
s = s.replace(old_gnt, new_gnt)

# 6) rb_cnt：恢复
s = s.replace("""          // ★ skid 已占（真反压）时冻结消费：冻结窗口 <=3 拍（量化流水在飞）< GRP_BEATS=4
          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - (((rb_cnt != 4'd0) && !skid_v) ? 4'd1 : 4'd0);
          if ((rb_cnt != 4'd0) && !skid_v) begin""",
"""          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - ((rb_cnt != 4'd0) ? 4'd1 : 4'd0);
          if (rb_cnt != 4'd0) begin""")

# 7) 收尾条件去掉 skid_v
s = s.replace("&& (sub_beat == 3'd0) && !wr_pending && !skid_v) begin", "&& (sub_beat == 3'd0) && !wr_pending) begin")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('reverted' if s != orig else 'no change')
print('remaining skid refs:', s.count('skid'))
