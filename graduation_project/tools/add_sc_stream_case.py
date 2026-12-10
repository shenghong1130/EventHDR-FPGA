# mux 独立 TB：加「SC 连续请求」用例 —— 检查每笔 SC 写的 WSTRB 是否与它自己的 AWADDR lane 一致
#   背景：写数据的字节选通用的是【全局】sc_lane_q，而地址 wr_addr_q 在 W_IDLE 锁存；
#         若两者之间来了新的 SC 请求，就会出现"地址是旧的、选通是新的"⇒ 选通落在错 lane。
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()
if 'sc_strb_bad' in s:
    print('exists')
    raise SystemExit

# 1) 检查器（模块级）
anchor = "  // ---------------- 主口 R 逐拍 trace ----------------"
assert anchor in s
chk_blk = """  // ---------------- SC 写 WSTRB 一致性检查 ----------------
  logic [63:0] ck_awaddr = 0;
  logic [2:0]  ck_awsize = 0;
  logic [7:0]  ck_awlen  = 0;
  logic        ck_armed  = 0;
  int unsigned sc_strb_bad = 0;
  int unsigned sc_wr_seen  = 0;
  always @(posedge clk) begin
    if (m_axi_awvalid && m_axi_awready) begin
      ck_awaddr <= m_axi_awaddr; ck_awsize <= m_axi_awsize; ck_awlen <= m_axi_awlen;
      ck_armed <= 1'b1;
    end
    if (ck_armed && m_axi_wvalid && m_axi_wready) begin
      ck_armed <= 1'b0;
      if (ck_awsize == 3'd2 && ck_awlen == 8'd0) begin   // 单拍 4 字节写
        logic [31:0] exp;
        exp = 32'hF << ({27'd0, ck_awaddr[4:2]} * 4);
        sc_wr_seen <= sc_wr_seen + 1;
        if (m_axi_wstrb != exp) sc_strb_bad <= sc_strb_bad + 1;
      end
    end
  end

"""
s = s.replace(anchor, chk_blk + anchor, 1)

# 2) 任务：连续 SC 请求
task = """  // 连续 SC 请求（地址 lane 不断变化）—— 复现"全局 sc_lane_q 被后续请求覆盖"
  task automatic sc_stream(input int n);
    int i, t;
    for (i = 0; i < n; i++) begin
      sc_addr      = 64'h0000_1000 + 64'(i) * 64'd8;   // lane: 0,8,16,24 循环
      sc_req_tag   = 2'(i % 4);
      sc_word_sel  = '0;
      sc_req = 1'b1;
      t = 0;
      while (!sc_gnt && t < 200) begin @(posedge clk); t++; end
      // 不等写完成，立刻发下一个 ⇒ 制造 sc_lane_q 被覆盖的窗口
    end
    sc_req = 1'b0;
    t = 0;
    while (t < 4000) begin @(posedge clk); t++; end
  endtask

"""
s = s.replace("  // ---------------- 主流程 ----------------", task + "  // ---------------- 主流程 ----------------", 1)

# 3) 主流程里加用例
use = """    // T7b SC 连续请求：WSTRB 必须与各自地址的 lane 一致
    begin
      int b0, w0;
      b0 = sc_strb_bad; w0 = sc_wr_seen;
      wait_idle();
      sc_stream(48);
      chk((sc_wr_seen - w0) > 0, $sformatf("SC 连续请求：观察到 %0d 笔 4B 写", sc_wr_seen - w0));
      chk((sc_strb_bad - b0) == 0,
          $sformatf("SC 连续请求：WSTRB lane 错位 %0d 次（应 0）", sc_strb_bad - b0));
    end

"""
s = s.replace("    // 全局判据", use + "    // 全局判据", 1)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('sc_stream case added')
