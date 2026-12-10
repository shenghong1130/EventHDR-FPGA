# 一次定位用：首错（地址归属修正）+ 前 8 笔错误样本 + 几何
#   0x0C0 : {rresp_cnt, bresp_cnt, orphan_cnt}
#   0x0C4/0x0C8 : 首错地址 低/高 32（写用 wr_ctx_addr[rfifo_rp]，读用 ar_addr_q）
#   0x0CC : 首错元数据 [0]valid [1]is_write [2]is_bresp [3]is_sc [4]is_2beat [15:8]len [18:16]size [30:19]addr[11:0]
#   0x0D0..0x0EC : 前 8 笔错误地址（低 32 位，按发生顺序）
#   0x0F0 : {[3:0]err_n, [19:4] 每笔 2 位方向 {is_write,is_bresp}}
import io

# ---------------- ① mux ----------------
P1 = 'rtl/rtl/axi_master_mux_multi.sv'
s = io.open(P1, encoding='utf-8').read()

# 端口
a = "  output logic [2:0]  axi_err_info    // [0]写/读 [1]B/R [2]valid"
assert a in s, 'port anchor'
if 'axi_err_log' not in s:
    s = s.replace(a, a + ",\n  output logic [255:0] axi_err_log,   // 前 8 笔错误地址（低 32 位 × 8）\n"
                          "  output logic [31:0]  axi_err_meta   // {err_n, 8×2bit 方向}", 1)

# AR 地址锁存
b = "      m_axi_arvalid <= 1'b0;"
assert b in s, 'ar anchor'
if 'ar_addr_q' not in s:
    s = s.replace(b, b + "\n            ar_addr_q <= m_axi_araddr;   // 记下这笔 AR 的地址（错误时溯源用）", 1)

# 声明 + 捕获逻辑整体替换
old = """  // ★ 首错现场：第一笔非 OKAY 响应的地址与方向（只记第一次）
  logic [63:0] err_addr_q;
  logic [2:0]  err_info_q;
  assign axi_err_addr = err_addr_q;
  assign axi_err_info = err_info_q;"""
new = """  // ★ 首错现场（v2）：地址按**上下文归属**取（写=wr_ctx_addr[rfifo_rp]，读=ar_addr_q），
  //   并额外记录前 8 笔错误地址样本，便于一次定位（同页偏移 vs 分散 vs 越界）。
  logic [63:0] err_addr_q;
  logic [31:0] err_meta_q;
  logic [63:0] ar_addr_q;
  logic [31:0] err_log [0:7];
  logic [15:0] err_dir;
  logic [3:0]  err_n;
  integer k;

  assign axi_err_addr = err_addr_q;
  assign axi_err_info = err_meta_q[2:0];
  assign axi_err_meta = {12'd0, err_n, err_dir};
  genvar gi;
  generate
    for (gi = 0; gi < 8; gi++) begin : g_log
      assign axi_err_log[gi*32 +: 32] = err_log[gi];
    end
  endgenerate"""
assert old in s, 'capture anchor'
s = s.replace(old, new)

# 复位
c = """      err_addr_q <= 64'd0;
      err_info_q <= 3'd0;"""
assert c in s, 'rst anchor'
s = s.replace(c, """      err_addr_q <= 64'd0;
      err_meta_q <= 32'd0;
      ar_addr_q  <= 64'd0;
      err_dir    <= 16'd0;
      err_n      <= 4'd0;
      for (k = 0; k < 8; k++) err_log[k] <= 32'd0;""")

# 捕获主体
old2 = """      // 只记第一笔：写方向记当前 AW 上下文地址，读方向记当前 AR 地址
      if (!err_info_q[2]) begin
        if (m_axi_bvalid && (m_axi_bresp != 2'b00)) begin
          err_addr_q <= wr_addr_q;  err_info_q <= 3'b111;   // 写/B/valid
        end else if (m_axi_rvalid && (m_axi_rresp != 2'b00)) begin
          err_addr_q <= rd_addr_q;   err_info_q <= 3'b011;   // 读/R/valid
        end
      end"""
new2 = """      // ---- 错误样本记录（前 8 笔）----
      if ((m_axi_bvalid && (m_axi_bresp != 2'b00)) ||
          (m_axi_rvalid && (m_axi_rresp != 2'b00))) begin
        if (err_n < 4'd8) begin
          // 写方向的地址必须取上下文 FIFO 队首（这笔 B 的真正主人）
          err_log[err_n] <= (m_axi_bvalid && (m_axi_bresp != 2'b00))
                            ? wr_ctx_addr[wr_fifo_rp][31:0]
                            : ar_addr_q[31:0];
          err_dir[err_n*2 +: 2] <= {(m_axi_bvalid && (m_axi_bresp != 2'b00)),
                                    ~(m_axi_bvalid && (m_axi_bresp != 2'b00))};
          err_n <= err_n + 4'd1;
        end
        // 首错的完整现场
        if (!err_meta_q[0]) begin
          if (m_axi_bvalid && (m_axi_bresp != 2'b00)) begin
            err_addr_q <= wr_ctx_addr[wr_fifo_rp];
            err_meta_q <= {wr_ctx_addr[wr_fifo_rp][11:0], 2'd0, wr_ctx_2b[wr_fifo_rp],
                           wr_ctx_is_sc[wr_fifo_rp],
                           1'b1, 1'b1,  1'b1,   // is_bresp, is_write, valid
                           8'd0, 3'd0};          // len/size 由 is_sc/is_2b 推导
          end else begin
            err_addr_q <= ar_addr_q;
            err_meta_q <= {ar_addr_q[11:0], 2'd0, sc_2beat_ok, sc_rd_active,
                           1'b0, 1'b0,  1'b1,
                           8'd0, 3'd0};
          end
        end
      end"""
assert old2 in s, 'cap2 anchor'
s = s.replace(old2, new2)

io.open(P1, 'w', encoding='utf-8', newline='\n').write(s)
print('mux: errlog v2 applied')

# ---------------- ② top ----------------
P2 = 'rtl/rtl/efhi_preprocess_top.sv'
t = io.open(P2, encoding='utf-8').read()
if 'dbg_log_bus' not in t:
    t = t.replace("logic [31:0] dbg7_state;                 // 0x0C8 首错方向",
                  "logic [31:0] dbg7_state;                 // 0x0C8 首错方向\n"
                  "logic [255:0] dbg_log_bus;               // 0x0D0~0x0EC 前 8 笔错误地址\n"
                  "logic [31:0]  dbg_log_meta;              // 0x0F0 {err_n, dirs}", 1)
    t = t.replace("  .dbg7_state(dbg7_state),",
                  "  .dbg7_state(dbg7_state),\n  .dbg_log_bus(dbg_log_bus),\n  .dbg_log_meta(dbg_log_meta),", 1)
    t = t.replace(".axi_err_info(dbg7_state[2:0])",
                  ".axi_err_info(dbg7_state[2:0]), .axi_err_log(dbg_log_bus), .axi_err_meta(dbg_log_meta)", 1)
    io.open(P2, 'w', encoding='utf-8', newline='\n').write(t)
    print('top: dbg_log wired')

# ---------------- ③ ctrl_regs ----------------
P3 = 'rtl/rtl/ctrl_regs_axi_lite.sv'
c3 = io.open(P3, encoding='utf-8').read()
if 'dbg_log_bus' not in c3:
    a3 = "  input  logic [31:0] dbg7_state,          // 0x0CC 首错方向"
    assert a3 in c3, 'ctrl port anchor'
    c3 = c3.replace(a3, a3 + "\n  input  logic [255:0] dbg_log_bus,        // 0x0D0~0x0EC 错误样本\n"
                             "  input  logic [31:0]  dbg_log_meta,       // 0x0F0", 1)
    a4 = "        12'h0CC:                 s_axi_rdata <= dbg7_state;        // 首错方向"
    assert a4 in c3, 'ctrl case anchor'
    add = a4
    for i in range(8):
        add += f"\n        12'h{0x0D0 + i*4:03X}:                 s_axi_rdata <= dbg_log_bus[{i*32 + 31}:{i*32}];   // 错误样本 #{i}"
    add += "\n        12'h0F0:                 s_axi_rdata <= dbg_log_meta;      // {err_n, 8x2bit 方向}"
    c3 = c3.replace(a4, add, 1)
    io.open(P3, 'w', encoding='utf-8', newline='\n').write(c3)
    print('ctrl: 0x0D0~0x0F0 added')
