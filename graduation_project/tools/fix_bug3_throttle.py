# bug3 最终修法：写侧 8 深 FIFO（不丢弃）+ 按 FIFO 占用**限流读请求**（不冻结消费）
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 0) 先撤掉上一版的 !wr_pending 限流
s = s.replace("""          // ★ 慢 B（B>=100 拍）实测：owner 队列会被填满（一次 86 万拍），此时若继续
          //   高速产写就只能覆盖 ⇒ event_int8 丢 2/3。修法：写未授权时**不再发起新读**
          //   （只限流、不消费在飞数据 ⇒ 不丢拍），吞吐自然随 B 速率下降。
          else if ((rq_out < 2'd2) && (iss_cnt < total_beats)
                   && !wr_pending
                   && ((7'(RB_D) - rb_cnt) >= 7'(RB_REQ))) begin""",
"""          else if ((rq_out < 2'd2) && (iss_cnt < total_beats)
                   && ((7'(RB_D) - rb_cnt) >= 7'(RB_REQ))) begin""")

# 1) 声明 FIFO
a = "  logic              rb_v;               // rb_do 有效（上一拍装好，本拍消费）"
assert a in s, 'decl anchor'
s = s.replace(a, a + """
  // ★ 慢 B 实测（2026-10-21，B=200）：owner 队列满 → 写授权速率被压到 1/200 拍，
  //   而量化器每 4 拍就产一笔 ⇒ 无条件覆盖 wr_addr/wr_data ⇒ 丢 2/3 的写。
  //   修法：① 8 深后备 FIFO（不丢任何一笔）；② FIFO 占用 >=4 时**停止发起新读请求**
  //   （只限流，不冻结消费 ⇒ 不会错拍）；在飞 <=3 拍最多再凑满 1 组 ⇒ 不会溢出。
  localparam int WQ_D = 8;
  logic [63:0]       wq_a [0:WQ_D-1];
  logic [DATA_W-1:0] wq_d [0:WQ_D-1];
  logic [3:0]        wq_wp = 4'd0, wq_rp = 4'd0, wq_cnt = 4'd0;
  wire  wq_empty = (wq_cnt == 4'd0);
  wire  wq_hold  = (wq_cnt >= 4'd4);
  wire  grp_now  = q_vld && (sub_beat == 3'(GRP_BEATS-1));
  wire  wq_push  = grp_now && wr_pending && !wq_hold;
  wire  wq_pop   = wr_gnt && !wq_empty;""")

# 2) 复位
s = s.replace("\n      wr_pending <= 1'b0;", "\n      wr_pending <= 1'b0;\n      wq_wp <= 4'd0; wq_rp <= 4'd0; wq_cnt <= 4'd0;", 1)

# 3) 组满：cur 直通 / 入 FIFO（不丢）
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
              end else if (wq_push) begin             // cur 忙 → 入 FIFO，**不覆盖**
                wq_a[wq_wp] <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
                wq_d[wq_wp] <= { q_bytes, out_word[DATA_W-65:0] };
                wq_wp       <= (wq_wp + 4'd1) % 4'(WQ_D);
              end
              sub_beat   <= 3'd0;
              wr_cnt     <= wr_cnt + 32'd1;"""
assert old_grp in s, 'grp anchor'
s = s.replace(old_grp, new_grp)

# 4) gnt：优先搬 FIFO
old_gnt = """          if (wr_gnt) begin
            wr_req     <= 1'b0;
            wr_pending <= 1'b0;
          end"""
new_gnt = """          if (wr_gnt) begin
            if (!wq_empty) begin
              wr_req     <= 1'b1;
              wr_addr    <= wq_a[wq_rp];
              wr_data    <= wq_d[wq_rp];
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              wq_rp      <= (wq_rp + 4'd1) % 4'(WQ_D);
            end else begin
              wr_req     <= 1'b0;
              wr_pending <= 1'b0;
            end
          end"""
assert old_gnt in s, 'gnt anchor'
s = s.replace(old_gnt, new_gnt)

# 5) FIFO 计数（单表达式）
a2 = "          // 出队到寄存器（供下一拍消费）；计数单点更新，避免多驱动"
assert a2 in s, 'cnt anchor'
s = s.replace(a2, a2 + "\n          wq_cnt <= wq_cnt + (wq_push ? 4'd1 : 4'd0) - (wq_pop ? 4'd1 : 4'd0);")

# 6) 读请求限流：FIFO 占用 >=4 时不再发新读
s = s.replace("""          else if ((rq_out < 2'd2) && (iss_cnt < total_beats)
                   && ((7'(RB_D) - rb_cnt) >= 7'(RB_REQ))) begin""",
"""          else if ((rq_out < 2'd2) && (iss_cnt < total_beats) && !wq_hold
                   && ((7'(RB_D) - rb_cnt) >= 7'(RB_REQ))) begin""")

# 7) 收尾条件加 FIFO 空
s = s.replace("&& (sub_beat == 3'd0) && !wr_pending) begin", "&& (sub_beat == 3'd0) && !wr_pending && wq_empty) begin")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('throttle+fifo patch applied' if s != orig else 'no change')
