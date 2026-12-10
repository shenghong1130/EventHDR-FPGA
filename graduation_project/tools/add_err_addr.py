# 首错现场捕获：第一笔非 OKAY 响应对应的地址与方向
#   0x0C4 : 首错地址 [63:0]
#   0x0C8 : { [0] 1=写/B 0=读/R , [1] 1=BRESP 0=RRESP , [2] err_valid }
import io

# ---------- ① mux ----------
P1 = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P1, encoding='utf-8').read()
if 'axi_err_addr' not in s:
    a = "  output logic [31:0] axi_err_sub     // [7:0] 孤儿B  [15:8] BRESP错  [23:16] RRESP错"
    assert a in s, 'port anchor'
    s = s.replace(a, a + ",\n  output logic [63:0] axi_err_addr,   // 首错地址\n  output logic [2:0]  axi_err_info    // [0]写/读 [1]B/R [2]valid", 1)

    b = "  // ★ 上板定位用：错误子码分别计数（哪个先发生、发生几次）"
    assert b in s, 'cnt anchor'
    s = s.replace(b, """  // ★ 首错现场：第一笔非 OKAY 响应的地址与方向（只记第一次）
  logic [63:0] err_addr_q;
  logic [2:0]  err_info_q;
  assign axi_err_addr = err_addr_q;
  assign axi_err_info = err_info_q;

""" + b, 1)

    # 复位 + 捕获（挂在子码计数的同一 always 块里）
    c = """      orphan_b_cnt  <= 8'd0;
      bresp_err_cnt <= 8'd0;
      rresp_err_cnt <= 8'd0;"""
    assert c in s, 'rst anchor'
    s = s.replace(c, c + """
      err_addr_q <= 64'd0;
      err_info_q <= 3'd0;""", 1)

    d = """      if (m_axi_bvalid && (m_axi_bresp != 2'b00))             bresp_err_cnt <= bresp_err_cnt + 8'd1;
      if (m_axi_rvalid && (m_axi_rresp != 2'b00))             rresp_err_cnt <= rresp_err_cnt + 8'd1;"""
    assert d in s, 'cap anchor'
    s = s.replace(d, d + """
      // 只记第一笔：写方向记当前 AW 上下文地址，读方向记当前 AR 地址
      if (!err_info_q[2]) begin
        if (m_axi_bvalid && (m_axi_bresp != 2'b00)) begin
          err_addr_q <= aw_addr_q;  err_info_q <= 3'b111;   // 写/B/valid
        end else if (m_axi_rvalid && (m_axi_rresp != 2'b00)) begin
          err_addr_q <= r_addr_q;   err_info_q <= 3'b011;   // 读/R/valid
        end
      end""", 1)

    io.open(P1, 'w', encoding='utf-8', newline='').write(s)
    print('mux: first-error capture added')

# ---------- ② top ----------
P2 = 'rtl/rtl/efhi_preprocess_top.sv'
t = io.open(P2, encoding='utf-8').read()
if 'dbg6_state' not in t:
    t = t.replace("logic [31:0] dbg5_state;                 // 0x0C0 调试寄存器 #5（AXI 错误子码）",
                  "logic [31:0] dbg5_state;                 // 0x0C0 调试寄存器 #5（AXI 错误子码）\n"
                  "logic [63:0] dbg6_state;                 // 0x0C4 首错地址\n"
                  "logic [31:0] dbg7_state;                 // 0x0C8 首错方向", 1)
    t = t.replace("  .dbg5_state(dbg5_state),",
                  "  .dbg5_state(dbg5_state),\n  .dbg6_state(dbg6_state),\n  .dbg7_state(dbg7_state),", 1)
    t = t.replace(".axi_err_sub(dbg5_state)",
                  ".axi_err_sub(dbg5_state), .axi_err_addr(dbg6_state), .axi_err_info(dbg7_state[2:0])", 1)
    io.open(P2, 'w', encoding='utf-8', newline='').write(t)
    print('top: dbg6/dbg7 wired')

# ---------- ③ ctrl_regs（0x0C4 低 32 位 + 0x0C8 高 32 位 + 0x0CC 方向）----------
P3 = 'rtl/rtl/ctrl_regs_axi_lite.sv'
c = io.open(P3, encoding='utf-8').read()
if 'dbg6_state' not in c:
    a3 = "  input  logic [31:0] dbg5_state,          // 0x0C0 AXI 错误子码"
    assert a3 in c, 'ctrl port anchor'
    c = c.replace(a3, a3 + "\n  input  logic [63:0] dbg6_state,          // 0x0C4/0x0C8 首错地址(低/高)\n  input  logic [31:0] dbg7_state,          // 0x0CC 首错方向", 1)
    a4 = "        12'h0C0:                 s_axi_rdata <= dbg5_state;  // 调试 #5：孤儿B/BRESP/RRESP 计数"
    assert a4 in c, 'ctrl case anchor'
    c = c.replace(a4, a4 +
      "\n        12'h0C4:                 s_axi_rdata <= dbg6_state[31:0];   // 首错地址低 32 位"
      "\n        12'h0C8:                 s_axi_rdata <= dbg6_state[63:32];  // 首错地址高 32 位"
      "\n        12'h0CC:                 s_axi_rdata <= dbg7_state;        // 首错方向", 1)
    io.open(P3, 'w', encoding='utf-8', newline='').write(c)
    print('ctrl: 0x0C4/0x0C8/0x0CC added')
