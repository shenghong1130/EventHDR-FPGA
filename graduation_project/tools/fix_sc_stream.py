# 修 mux 独立自测的 SC 用例：
#   ① sc_stream 每次 sc_gnt 后必须撤销 sc_req（否则 sc_req_seen 不清，后续永不授权 ⇒ 样本为空）
#   ② 加"字节通道观察器"：每笔 4B 写校验 awaddr 的 lane 与 wstrb / wdata 落位是否一致
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()

# ---------- ① 修 sc_stream ----------
old_task = """  task automatic sc_stream(input int n);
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
  endtask"""
new_task = """  task automatic sc_stream(input int n);
    int i, t;
    for (i = 0; i < n; i++) begin
      sc_addr      = 64'h0000_1000 + 64'(i) * 64'd8;   // lane: 0,8,16,24 循环
      sc_req_tag   = 2'(i % 4);
      sc_word_sel  = '0;
      sc_wdata_lo  = '0;
      sc_wdata_lo[2'd0 +: 32] = 32'hA5C3_0000 + 32'(i);   // 期望落到 lane 的那 4 字节
      exp_lane     = sc_addr[4:0];
      exp_data     = 32'hA5C3_0000 + 32'(i);
      exp_valid    = 1'b1;
      sc_req = 1'b1;
      t = 0;
      while (!sc_gnt && t < 200) begin @(posedge clk); t++; end
      // ★ 必须撤销 sc_req：mux 的 sc_req_seen 只在 !sc_req 时清，否则后续请求永不授权
      sc_req = 1'b0;
      @(posedge clk);          // 至少一个低拍，让 sc_req_seen 清掉
      t = 0;
      while (dut.sc_busy && t < 400) begin @(posedge clk); t++; end   // 等上一笔 RMW 结束
    end
    sc_req = 1'b0;
    t = 0;
    while (t < 4000) begin @(posedge clk); t++; end
  endtask"""
assert old_task in s, 'sc_stream anchor miss'
s = s.replace(old_task, new_task)

# ---------- ② 字节通道观察器 ----------
if 'sc_data_bad' not in s:
    anchor = "  // ---------------- SC 写 WSTRB 一致性检查 ----------------"
    assert anchor in s, 'checker anchor miss'
    add = """  // ---------------- SC 写字节通道落位观察 ----------------
  logic [4:0]  exp_lane  = 5'd0;
  logic [31:0] exp_data  = 32'd0;
  logic        exp_valid = 1'b0;
  int unsigned sc_data_bad = 0;      // 数据没落在期望字节通道
  int unsigned sc_lane_bad  = 0;     // AWADDR 的 lane 与请求时记录的不一致
  int unsigned sc_wr_total  = 0;     // 观察到的 4B 写笔数
"""
    s = s.replace(anchor, add + anchor, 1)

    old_chk = """      if (ck_awsize == 3'd2 && ck_awlen == 8'd0) begin   // 单拍 4 字节写
        logic [31:0] exp;
        exp = 32'hF << ({27'd0, ck_awaddr[4:2]} * 4);
        sc_wr_seen <= sc_wr_seen + 1;
        if (m_axi_wstrb != exp) sc_strb_bad <= sc_strb_bad + 1;
      end"""
    # 上面这处已被前面的重命名脚本改成 m_aw*/m_w*，用实际文本匹配
    if old_chk not in s:
        old_chk = old_chk.replace('m_axi_awsize', 'ck_awsize')  # 占位，下面用通用替换
    new_chk = """      if (ck_awsize == 3'd2 && ck_awlen == 8'd0) begin   // 单拍 4 字节写
        logic [31:0] exp;
        exp = 32'hF << ({27'd0, ck_awaddr[4:2]} * 4);
        sc_wr_seen <= sc_wr_seen + 1;
        sc_wr_total <= sc_wr_total + 1;
        if (m_wstrb != exp) sc_strb_bad <= sc_strb_bad + 1;
        if (exp_valid) begin
          if (ck_awaddr[4:0] != exp_lane) sc_lane_bad <= sc_lane_bad + 1;
          if (m_wdata[exp_lane * 8 +: 32] != exp_data) sc_data_bad <= sc_data_bad + 1;
          exp_valid <= 1'b0;
        end
      end"""
    # 兼容两种写法
    ok = False
    for cand in [old_chk,
                 old_chk.replace('m_axi_wstrb', 'm_wstrb').replace('m_axi_awsize', 'ck_awsize')]:
        if cand in s:
            s = s.replace(cand, new_chk); ok = True; break
    assert ok, 'checker body anchor miss'

    # 用例：增加两个断言
    old_case = """      chk((sc_strb_bad - b0) == 0,
          $sformatf("SC 连续请求：WSTRB lane 错位 %0d 次（应 0）", sc_strb_bad - b0));"""
    new_case = """      chk((sc_strb_bad - b0) == 0,
          $sformatf("SC 连续请求：WSTRB lane 错位 %0d 次（应 0）", sc_strb_bad - b0));
      chk((sc_wr_total - w1) > 0, $sformatf("SC 连续请求：观察到 %0d 笔 4B 写（样本非空）", sc_wr_total - w1));
      chk((sc_lane_bad - l0) == 0,
          $sformatf("SC 连续请求：AWADDR lane 与请求不一致 %0d 次（应 0）", sc_lane_bad - l0));
      chk((sc_data_bad - d0) == 0,
          $sformatf("SC 连续请求：数据未落在期望字节通道 %0d 次（应 0）", sc_data_bad - d0));"""
    assert old_case in s, 'case anchor miss'
    s = s.replace(old_case, new_case)

    old_decl = "      int b0, w0;\n      b0 = sc_strb_bad; w0 = sc_wr_seen;"
    new_decl = "      int b0, w0, w1, l0, d0;\n      b0 = sc_strb_bad; w0 = sc_wr_seen; w1 = sc_wr_total; l0 = sc_lane_bad; d0 = sc_data_bad;"
    assert old_decl in s, 'decl anchor miss'
    s = s.replace(old_decl, new_decl)

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('sc_stream fixed + lane observer added')
