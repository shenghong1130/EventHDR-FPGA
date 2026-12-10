import io, subprocess

# ① 回退 mux（scan_req_seen 会死锁）
subprocess.run(['git', 'checkout', '--', 'rtl/rtl/axi_master_mux_multi.sv'], check=True)
print('mux reverted to baseline')

# ② absmax_quant：加 in_flight 输入 + scan_last_seen，S_SCAN 只在"无在途"后切遍
P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
assert 'in_flight' not in s

# 端口
old = '  output logic        clip_seen'
assert old in s
s = s.replace(old, old + ',\n  input  logic [31:0] in_flight        // AXI 主口在途事务数（切遍前排水用）', 1)

# 标志声明
old = '  logic        req_hold;'
assert old in s
s = s.replace(old, '  logic        scan_last_seen;             // 本遍 rd_last 已到（等排水后再切遍）\n' + old, 1)

# 复位
old = "      req_hold   <= 1'b0;"
assert old in s
s = s.replace(old, "      req_hold   <= 1'b0;\n      scan_last_seen <= 1'b0;", 1)

# S_SCAN：记录 rd_last，等排水再切
old = """    S_SCAN: begin
      if (rd_valid) begin
        req_hold <= 1'b0;                     // 请求已开始
        if (scan_max > m_reg) m_reg <= scan_max;
        rd_cnt <= rd_cnt + 32'd1;
        if (rd_last) state <= S_BROAD;
      end
    end"""
new = """    S_SCAN: begin
      if (rd_valid) begin
        req_hold <= 1'b0;                     // 请求已开始
        if (scan_max > m_reg) m_reg <= scan_max;
        rd_cnt <= rd_cnt + 32'd1;
        if (rd_last) scan_last_seen <= 1'b1;  // 本遍最后一拍已到
      end
      // ★ 2026-10-22：切遍前排水 —— 等 AXI 主口在途事务归零再进下一遍。
      //   原因：mux 可能重复受理同一 scan 请求（ABS 背靠背请求 + rd_active 提前清），
      //   多出的 64 拍在慢 B 下会迟到并落进【量化遍】⇒ event 输出后移 512 B
      //   （板上实测 380325→380837）。排水后这些拍在本遍内被吃掉，下一遍干净。
      if (scan_last_seen && (in_flight == 32'd0)) begin
        state <= S_BROAD;
        scan_last_seen <= 1'b0;
      end
    end"""
assert old in s, 'S_SCAN anchor'
s = s.replace(old, new, 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('absmax: drain added')

# ③ top：把 mux_outstanding 接进 absmax
P = 'rtl/rtl/efhi_preprocess_top.sv'
s = io.open(P, encoding='utf-8').read()
old = '.absmax(absmax_v), .out_bytes(out_bytes_v)'
assert old in s
s = s.replace(old, old + ', .in_flight(mux_outstanding)', 1)
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('top: in_flight wired')
