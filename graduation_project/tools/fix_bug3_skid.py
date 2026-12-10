# bug3 修复：量化器"组满覆盖待授权写" ⇒ 慢 B 下丢写（event_int8 零空洞）
# 方案：cur(1 笔在呈) + skid(1 笔暂存)，正确处理 "gnt 与 新组到达同拍"；
#       仅当 skid 已占（真反压）时冻结前级消费，冻结窗口 <=3 拍 < GRP_BEATS=4。
import io

P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# ---------- 1) skid 声明（只含自身，不引用后续信号） ----------
anchor = "  logic              rb_v;               // rb_do 有效（上一拍装好，本拍消费）"
assert anchor in s, 'decl anchor miss'
s = s.replace(anchor, (
"  logic              rb_v;               // rb_do 有效（上一拍装好，本拍消费）\n"
"  // ★ 上板/慢 B（B>=100 拍）实测（2026-10-21）：组满时无条件覆盖 wr_addr/wr_data，\n"
"  //   若上一笔还没被 wr_gnt（owner 队列/写 FIFO 反压），该笔写**永久丢失** ⇒\n"
"  //   event_int8 出现零空洞（B=1 时授权即时，故测不出来）。\n"
"  //   修法：cur（1 笔在呈）+ skid（1 笔暂存）；skid 占用时冻结前级消费。\n"
"  logic              skid_v = 1'b0;\n"
"  logic [63:0]       skid_addr = '0;\n"
"  logic [DATA_W-1:0] skid_data = '0;"
))

# ---------- 2) grp_now 等组合辅助（放在 q_bytes 之后，避免前向引用） ----------
qa = "wire [63:0] q_bytes = { q_lane[7], q_lane[6], q_lane[5], q_lane[4],"
i = s.find(qa)
assert i >= 0, 'q_bytes anchor miss'
j = s.find(';', i) + 1
s = s[:j] + (
"\n  // 本拍是否有\"组满\"发生（与消费块同条件）；gnt 同拍时用它把新组直接装进 cur\n"
"  wire  grp_now      = q_vld && (sub_beat == 3'(GRP_BEATS-1));\n"
"  wire [63:0] grp_addr_now = out_addr + 64'(wr_cnt) * 64'(DATA_W/8);\n"
"  wire [DATA_W-1:0] grp_data_now = { q_bytes, out_word[DATA_W-65:0] };") + s[j:]

# ---------- 3) 复位：清 skid ----------
# 用换行锚定，避免误匹配 if (wr_gnt) 里 12 空格缩进的同名行
s = s.replace("\n      wr_pending <= 1'b0;\n", "\n      wr_pending <= 1'b0;\n      skid_v     <= 1'b0;\n")

# ---------- 4) 组满：cur / skid 分流（处理同拍 gnt） ----------
old_grp = """            if (sub_beat == 3'(GRP_BEATS-1)) begin
              // 组满：发 1 个 256-bit 写（数据 = 先前攒的 24B + 本拍 8B）
              //   注：靠下方"wr_pending 时冻结消费"保证走到这里时上一笔必已被授权
              //   （管线在飞 ≤3 拍 < GRP_BEATS=4 ⇒ 冻结后不可能再凑满一组）。
              wr_req     <= 1'b1;
              wr_addr    <= out_addr + 64'(wr_cnt) * 64'(DATA_W/8);
              wr_data    <= { q_bytes, out_word[DATA_W-65:0] };
              wr_strb    <= {(DATA_W/8){1'b1}};
              wr_pending <= 1'b1;
              sub_beat   <= 3'd0;
              wr_cnt     <= wr_cnt + 32'd1;"""
new_grp = """            if (sub_beat == 3'(GRP_BEATS-1)) begin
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
assert old_grp in s, 'grp anchor miss'
s = s.replace(old_grp, new_grp)

# ---------- 5) gnt：优先搬 skid；同拍有新组则直接进 cur ----------
old_gnt = """          if (wr_gnt) begin
            wr_req     <= 1'b0;
            wr_pending <= 1'b0;
          end"""
new_gnt = """          if (wr_gnt) begin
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
assert old_gnt in s, 'gnt anchor miss'
s = s.replace(old_gnt, new_gnt)

# ---------- 6) 前级冻结：仅在 skid 已占时 ----------
old_rb = """          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - ((rb_cnt != 4'd0) ? 4'd1 : 4'd0);
          if (rb_cnt != 4'd0) begin"""
new_rb = """          // ★ skid 已占（真反压）时冻结消费：冻结窗口 <=3 拍（量化流水在飞）< GRP_BEATS=4
          rb_cnt <= rb_cnt + (rd_valid ? 4'd1 : 4'd0) - (((rb_cnt != 4'd0) && !skid_v) ? 4'd1 : 4'd0);
          if ((rb_cnt != 4'd0) && !skid_v) begin"""
assert old_rb in s, 'rb anchor miss'
s = s.replace(old_rb, new_rb)

# ---------- 7) 收尾条件加 !skid_v ----------
s = s.replace("&& (sub_beat == 3'd0) && !wr_pending) begin", "&& (sub_beat == 3'd0) && !wr_pending && !skid_v) begin")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('bug3 skid patch applied' if s != orig else 'no change')
