# ① mux：加错误子码计数（孤儿B / BRESP错 / RRESP错）并输出
# ② top：接到 0x0C0
# ③ ctrl_regs：加 dbg5_state 端口与译码
import io

# ---------- ① mux ----------
P1 = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P1, encoding='utf-8').read()

# 端口
a = "  output logic [3:0]  axi_err_code"
assert a in s, 'port anchor'
if 'axi_err_sub' not in s:
    s = s.replace(a, a + ",\n  output logic [31:0] axi_err_sub     // [7:0] 孤儿B  [15:8] BRESP错  [23:16] RRESP错", 1)

# 计数器 + 判定（放在 axi_err_code 的 always 块旁）
b = "  always_ff @(posedge clk or negedge reset_n) begin\n    if (!reset_n) axi_err_code <= 4'd0;"
assert b in s, 'err block anchor'
if 'orphan_b_cnt' not in s:
    s = s.replace(b, """  // ★ 上板定位用：错误子码分别计数（哪个先发生、发生几次）
  logic [7:0] orphan_b_cnt, bresp_err_cnt, rresp_err_cnt;
  assign axi_err_sub = {8'd0, rresp_err_cnt, bresp_err_cnt, orphan_b_cnt};

  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      orphan_b_cnt  <= 8'd0;
      bresp_err_cnt <= 8'd0;
      rresp_err_cnt <= 8'd0;
    end else begin
      if (b_hs && wr_empty)                                   orphan_b_cnt  <= orphan_b_cnt  + 8'd1;
      if (m_axi_bvalid && (m_axi_bresp != 2'b00))             bresp_err_cnt <= bresp_err_cnt + 8'd1;
      if (m_axi_rvalid && (m_axi_rresp != 2'b00))             rresp_err_cnt <= rresp_err_cnt + 8'd1;
    end
  end

""" + b, 1)

io.open(P1, 'w', encoding='utf-8', newline='').write(s)
print('mux: err sub counters added')

# ---------- ② top ----------
P2 = 'rtl/rtl/efhi_preprocess_top.sv'
t = io.open(P2, encoding='utf-8').read()

if 'dbg5_state' not in t:
    t = t.replace("logic [31:0] dbg4_state;                 // 0x0BC 调试寄存器 #4（abs.iss_cnt / ifq）",
                  "logic [31:0] dbg4_state;                 // 0x0BC 调试寄存器 #4（abs.iss_cnt / ifq）\n"
                  "logic [31:0] dbg5_state;                 // 0x0C0 调试寄存器 #5（AXI 错误子码）", 1)
    t = t.replace("  .dbg4_state(dbg4_state),",
                  "  .dbg4_state(dbg4_state),\n  .dbg5_state(dbg5_state),", 1)
    # 接 mux 的 axi_err_sub
    t = t.replace(".outstanding_cnt(mux_outstanding), .axi_err_code(axi_err_code)",
                  ".outstanding_cnt(mux_outstanding), .axi_err_code(axi_err_code), .axi_err_sub(dbg5_state)", 1)
    io.open(P2, 'w', encoding='utf-8', newline='').write(t)
    print('top: dbg5 wired')
else:
    print('top: already')

# ---------- ③ ctrl_regs ----------
P3 = 'rtl/rtl/ctrl_regs_axi_lite.sv'
c = io.open(P3, encoding='utf-8').read()
if 'dbg5_state' not in c:
    a3 = "  input  logic [31:0] dbg4_state,          // 0x0BC 只读调试寄存器 #4（已发拍数 / 在途占用）"
    assert a3 in c, 'ctrl port anchor'
    c = c.replace(a3, a3 + "\n  input  logic [31:0] dbg5_state,          // 0x0C0 AXI 错误子码", 1)
    a4 = "        12'h0BC:                 s_axi_rdata <= dbg4_state;  // 调试 #4：abs.iss_cnt / ifq / wr_fifo"
    assert a4 in c, 'ctrl case anchor'
    c = c.replace(a4, a4 + "\n        12'h0C0:                 s_axi_rdata <= dbg5_state;  // 调试 #5：孤儿B/BRESP/RRESP 计数", 1)
    io.open(P3, 'w', encoding='utf-8', newline='').write(c)
    print('ctrl: 0x0C0 added')
else:
    print('ctrl: already')
