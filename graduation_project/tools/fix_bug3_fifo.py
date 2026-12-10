# bug3 正确修法：组满覆盖待授权写 ⇒ 慢 B 下丢写（实测 75000→23446 笔）
#   1) cur 直通：!wr_pending 时与原实现**同拍装载** ⇒ B=1 时序完全不变
#   2) 后备 FIFO（4 深）：cur 忙时暂存，不覆盖
#   3) 只有 FIFO 到 2 笔（真反压）时才冻结前级消费；量化流水在飞 <=3 拍 < GRP_BEATS=4
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ---------- 1) 声明 ----------
a = "  logic              rb_v;               // rb_do 有效（上一拍装好，本拍消费）"
assert a in s, 'decl anchor'
s = s.replace(a, a + """
  // ★ 上板/慢 B 实测（2026-10-21，B=200）：组满时无条件覆盖 wr_addr/wr_data，
  //   若上一笔还没被 wr_gnt（mux 写上下文 FIFO 反压），该笔写永久丢失 ——
  //   实测 75,000 笔只剩 23,446 笔，event_int8 错 135,877 B。
  //   修法：cur 直通（!wr_pending 时同拍装载，B=1 时序不变）+ 4 深后备 FIFO；
  //         FIFO 攒到 2 笔（真反压）才冻结前级消费。
  localparam int WQ_D = 4;
  logic [63:0]       wq_a [0:WQ_D-1];
  logic [DATA_W-1:0] wq_d [0:WQ_D-1];
  logic [2:0]        wq_wp = 3'd0, wq_rp = 3'd0, wq_cnt = 3'd0;
  wire  wq_empty = (wq_cnt == 3'd0);
  wire  wq_stall = (wq_cnt >= 3'd2);
  wire  grp_now  = q_vld && (sub_beat == 3'(GRP_BEATS-1));
  wire  wq_push  = grp_now && wr_pending && !wq_stall;
  wire  wq_pop   = wr_gnt && !wq_empty;""")

# ---------- 2) 复位清 FIFO ----------
s = s.replace("\n      wr_pending <= 1'b0;", "\n      wr_pending <= 1'b0;\n      wq_wp <= 3'd0; wq_rp <= 3'd0; wq_cnt <= 3'd0;", 1)

# ---------- 3) 组满：cur 直通 / 压 FIFO ----------
old_grp = """              // 组满：发 1 个 256-bit 写（数据 = 先前攒的 24B + 本拍 8B）
              wr_req     <= 1'b1;
              wr_addr    <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
              wr_data    <= { q_bytes, out_word[DATA_W-65:0] };
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              sub_beat   <= 3'd0;
              wr_cnt     <= wr_cnt + 32'd1;"""
new_grp = """              // 组满：发 1 个 256-bit 写（数据 = 先前攒的 24B + 本拍 8B）
              if (!wr_pending) begin                  // cur 空闲 → 直通（与旧实现同拍）
                wr_req     <= 1'b1;
                wr_addr    <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
                wr_data    <= { q_bytes, out_word[DATA_W-65:0] };
                wr_strb    <= {(DATA_W/8){1'b1}};
                wr_pending <= 1'b1;
              end else if (!wq_stall) begin           // cur 忙 → 入后备 FIFO，不覆盖
                wq_a[wq_wp] <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
                wq_d[wq_wp] <= { q_bytes, out_word[DATA_W-65:0] };
                wq_wp       <= (wq_wp + 3'd1) % 3'(WQ_D);
              end
              sub_beat   <= 3'd0;
              wr_cnt     <= wr_cnt + 32'd1;"""
assert old_grp in s, 'grp anchor'
s = s.replace(old_grp, new_grp)

# ---------- 4) gnt：优先搬 FIFO ----------
old_gnt = """          if (wr_gnt) begin
            wr_req     <= 1'b0;
            wr_pending <= 1'b0;
          end"""
new_gnt = """          if (wr_gnt) begin
            if (!wq_empty) begin                   // 后备 FIFO 有货 → 接上，请求保持有效
              wr_req     <= 1'b1;
              wr_addr    <= wq_a[wq_rp];
              wr_data    <= wq_d[wq_rp];
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              wq_rp      <= (wq_rp + 3'd1) % 3'(WQ_D);
            end else begin
              wr_req     <= 1'b0;
              wr_pending <= 1'b0;
            end
          end"""
assert old_gnt in s, 'gnt anchor'
s = s.replace(old_gnt, new_gnt)

# ---------- 5) FIFO 计数（单表达式） ----------
a2 = "          // 出队到寄存器（供下一拍消费）；计数单点更新，避免多驱动"
assert a2 in s, 'count anchor'
s = s.replace(a2, a2 + "\n          wq_cnt <= wq_cnt + (wq_push ? 3'd1 : 3'd0) - (wq_pop ? 3'd1 : 3'd0);")

# ---------- 6) 真反压时冻结前级 ----------
old_rb = """          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - ((rb_cnt != 4'd0) ? 4'd1 : 4'd0);
          if (rb_cnt != 4'd0) begin"""
new_rb = """          // ★ 真反压（后备 FIFO 已攒 2 笔）时冻结消费；在飞 <=3 拍 < GRP_BEATS=4 ⇒ 不会再凑满一组
          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - (((rb_cnt != 4'd0) && !wq_stall) ? 4'd1 : 4'd0);
          if ((rb_cnt != 4'd0) && !wq_stall) begin"""
assert old_rb in s, 'rb anchor'
s = s.replace(old_rb, new_rb)

# ---------- 7) 收尾条件加 FIFO 空 ----------
s = s.replace("&& (sub_beat == 3'd0) && !wr_pending) begin", "&& (sub_beat == 3'd0) && !wr_pending && wq_empty) begin")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('bug3 fifo patch applied' if s != orig else 'no change')
