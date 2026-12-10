# 重写 mux 自测的 SC 写检查器：按 **W 拍** 判（SC 写通常是 awlen=1 的 2-beat 合并写）
#   检查三项：① WSTRB 是否落在该拍的字节通道  ② AWADDR lane 是否与请求一致  ③ 数据是否落在期望通道
import io, re

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()

# 1) 删掉旧的检查器块（从标记到下一个标记）
start = s.find('  // ---------------- SC 写 WSTRB 一致性检查 ----------------')
end   = s.find('  // ---------------- 主口 R 逐拍 trace ----------------')
assert 0 < start < end, 'checker block not found'
new_blk = """  // ---------------- SC/OUT 写：按 W 拍校验字节通道 ----------------
  logic [63:0] ck_awaddr = 0;
  logic [2:0]  ck_awsize = 0;
  logic [7:0]  ck_awlen  = 0;
  logic [1:0]  wr_beat   = 0;
  logic        ck_armed  = 0;
  logic [4:0]  exp_lane  = 5'd0;      // 请求时记录的 lo 通道
  logic [31:0] exp_lo    = 32'd0;     // 请求时记录的 lo 数据
  logic [31:0] exp_hi    = 32'd0;     // 请求时记录的 hi 数据
  logic        exp_valid = 1'b0;
  int unsigned sc_strb_bad = 0;       // WSTRB 通道错
  int unsigned sc_lane_bad  = 0;      // AWADDR lane 与请求不一致
  int unsigned sc_data_bad  = 0;      // 数据未落在期望通道
  int unsigned sc_wr_seen   = 0;      // 观察到的 4B 写笔数（含 2-beat）
  int unsigned sc_wr_total  = 0;      // 观察到的 4B 写拍数

  always @(posedge clk) begin
    if (m_awvalid && m_awready) begin
      ck_awaddr <= m_awaddr; ck_awsize <= m_awsize; ck_awlen <= m_awlen;
      wr_beat <= 2'd0; ck_armed <= 1'b1;
    end
    if (ck_armed && m_wvalid && m_wready) begin
      if (ck_awsize == 3'd2) begin                      // 4 字节写（SC 通路）
        logic [4:0]  lane;
        logic [31:0] exp_stb, exp_dat;
        sc_wr_seen  <= sc_wr_seen + ((wr_beat == 2'd0) ? 1 : 0);
        sc_wr_total <= sc_wr_total + 1;
        lane    = (wr_beat == 2'd0) ? ck_awaddr[4:0] : (ck_awaddr + 64'd4)[4:0];
        exp_stb = 32'hF << ({27'd0, lane[4:2]} * 4);
        exp_dat = (wr_beat == 2'd0) ? exp_lo : exp_hi;
        if (m_wstrb != exp_stb) sc_strb_bad <= sc_strb_bad + 1;
        if (exp_valid) begin
          if (ck_awaddr[4:0] != exp_lane) sc_lane_bad <= sc_lane_bad + 1;
          if (m_wdata[lane * 8 +: 32] != exp_dat) sc_data_bad <= sc_data_bad + 1;
          if (wr_beat == 2'd0) exp_valid <= 1'b0;        // 一笔只判一次
        end
      end
      if (wr_beat >= ck_awlen) begin ck_armed <= 1'b0; wr_beat <= 2'd0; end
      else wr_beat <= wr_beat + 2'd1;
    end
  end

"""
s = s[:start] + new_blk + s[end:]

# 2) sc_stream 里同时记录 lo/hi 数据
s = s.replace("""      sc_wdata_lo  = '0;
      sc_wdata_lo[2'd0 +: 32] = 32'hA5C3_0000 + 32'(i);   // 期望落到 lane 的那 4 字节
      exp_lane     = sc_addr[4:0];
      exp_data     = 32'hA5C3_0000 + 32'(i);
      exp_valid    = 1'b1;""",
"""      sc_wdata_lo  = '0;
      sc_wdata_hi  = '0;
      sc_wdata_lo[2'd0 +: 32] = 32'hA5C3_0000 + 32'(i);   // lo 字
      sc_wdata_hi[2'd0 +: 32] = 32'h5A3C_0000 + 32'(i);   // hi 字
      exp_lane     = sc_addr[4:0];
      exp_lo       = 32'hA5C3_0000 + 32'(i);
      exp_hi       = 32'h5A3C_0000 + 32'(i);
      exp_valid    = 1'b1;""")

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('checker rewritten (per W beat)')
