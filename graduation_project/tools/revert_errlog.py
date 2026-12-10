# 回退 t7 的"错误采样"逻辑（8 笔样本 + err_dir + err_n + generate + 端口），
# 回到 t6 的简单捕获（板上实测 ACC=48562 可用）。
import io, re

# ---------- ① mux ----------
P = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P, encoding='utf-8').read()

# 1) 端口回退
s = s.replace(",\n  output logic [255:0] axi_err_log,   // 前 8 笔错误地址（低 32 位 × 8）\n"
              "  output logic [31:0]  axi_err_meta   // {err_n, 8×2bit 方向}", "")

# 2) 声明/捕获块回退
i = s.find('  // ★ 首错现场（v2）')
j = s.find('  // ★ 上板定位用：错误子码分别计数')
assert i > 0 and j > i, 'v2 block not found'
s = s[:i] + """  // 首错现场：第一笔非 OKAY 响应的地址与方向（只记第一次）
  logic [63:0] err_addr_q;
  logic [2:0]  err_info_q;
  logic [63:0] ar_addr_q;
  assign axi_err_addr = err_addr_q;
  assign axi_err_info = err_info_q;

""" + s[j:]

# 3) 复位块回退
s = s.replace("""      err_addr_q <= 64'd0;
      err_meta_q <= 32'd0;
      ar_addr_q  <= 64'd0;
      err_dir    <= 16'd0;
      err_n      <= 4'd0;
      for (k = 0; k < 8; k++) err_log[k] <= 32'd0;""",
"""      err_addr_q <= 64'd0;
      err_info_q <= 3'd0;""")

# 4) 捕获逻辑回退
i = s.find('      // ---- 错误样本记录（前 8 笔）----')
j = s.find('    end\n  end\n\n  always_ff @(posedge clk or negedge reset_n) begin\n    if (!reset_n) axi_err_code')
assert i > 0 and j > i, 'capture body not found'
s = s[:i] + """      // 只记第一笔：写方向记当前 AW 上下文地址，读方向记当前 AR 地址
      if (!err_info_q[2]) begin
        if (m_axi_bvalid && (m_axi_bresp != 2'b00)) begin
          err_addr_q <= wr_addr_q;  err_info_q <= 3'b111;
        end else if (m_axi_rvalid && (m_axi_rresp != 2'b00)) begin
          err_addr_q <= ar_addr_q;  err_info_q <= 3'b101;
        end
      end
""" + s[j:]

io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('mux reverted | err_log refs =', s.count('err_log'), '| err_meta refs =', s.count('err_meta_q'))

# ---------- ② top ----------
P2 = 'rtl/rtl/efhi_preprocess_top.sv'
t = io.open(P2, encoding='utf-8').read()
t = t.replace("logic [255:0] dbg_log_bus;               // 0x0D0~0x0EC 前 8 笔错误地址\n"
              "logic [31:0]  dbg_log_meta;              // 0x0F0 {err_n, dirs}\n", "")
t = t.replace("  .dbg_log_bus(dbg_log_bus),\n  .dbg_log_meta(dbg_log_meta),\n", "")
t = t.replace(", .axi_err_log(dbg_log_bus), .axi_err_meta(dbg_log_meta)", "")
io.open(P2, 'w', encoding='utf-8', newline='\n').write(t)
print('top reverted | dbg_log refs =', t.count('dbg_log'))

# ---------- ③ ctrl_regs ----------
P3 = 'rtl/rtl/ctrl_regs_axi_lite.sv'
c = io.open(P3, encoding='utf-8').read()
c = c.replace("\n  input  logic [255:0] dbg_log_bus,        // 0x0D0~0x0EC 错误样本\n"
              "  input  logic [31:0]  dbg_log_meta,       // 0x0F0", "")
for i in range(8):
    a = 0x0D0 + i * 4
    c = re.sub(r"\n *12'h%03X: *s_axi_rdata <= dbg_log_bus\[[^\]]+\];[^\n]*" % a, "", c)
c = re.sub(r"\n *12'h0F0: *s_axi_rdata <= dbg_log_meta;[^\n]*", "", c)
io.open(P3, 'w', encoding='utf-8', newline='\n').write(c)
print('ctrl reverted | dbg_log refs =', c.count('dbg_log'))
