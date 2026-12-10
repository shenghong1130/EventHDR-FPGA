# 加两个只读计数器，用于区分板上 event 丢组的两种可能：
#   A. 写请求没发出去      ⇒ dbg_wr_n < 75000
#   B. 发出去了但数据全 0  ⇒ dbg_wr_n == 75000 且 dbg_wr_zero >= 1
# 严格独立 always_ff，只增寄存器，不动功能路径。
import io, re

# ---------- 1) absmax_quant：加端口 + 计数器 ----------
P = 'rtl/rtl/absmax_quant.sv'
s = io.open(P, encoding='utf-8').read()
if 'dbg_wr_n' not in s:
    a = '  output logic        clip_seen'
    assert a in s, 'absmax port anchor'
    s = s.replace(a, a + ',\n  output logic [31:0] dbg_wr_n,       // 实际写握手笔数（仿真应 75000）\n  output logic [31:0] dbg_wr_zero', 1)

    # 计数器：放在 rq_out 饱和块附近之后（独立 always_ff）
    anchor = 'always_ff @(posedge clk or negedge reset_n) begin'
    idx = s.rfind(anchor)
    assert idx > 0, 'absmax always anchor'
    end = s.find('\n  end', idx)
    assert end > 0
    end = s.find('\n', end + 1) + 1
    blk = ('''
  // ★ 2026-10-22 板级取证：区分"没发出去"与"发出去但数据全 0"
  always_ff @(posedge clk or negedge reset_n) begin
    if (!reset_n) begin
      dbg_wr_n    <= 32'd0;
      dbg_wr_zero <= 32'd0;
    end else if (wr_req && wr_gnt) begin
      dbg_wr_n <= dbg_wr_n + 32'd1;
      if (wr_data == {DATA_W{1'b0}}) dbg_wr_zero <= dbg_wr_zero + 32'd1;
    end
  end
''')
    s = s[:end] + blk + s[end:]
    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
    print('absmax: ports + counters added')
else:
    print('absmax: already has counters')

# ---------- 2) top：接出来并送 ctrl_regs ----------
P = 'rtl/rtl/efhi_preprocess_top.sv'
s = io.open(P, encoding='utf-8').read()
if 'dbg7_state' not in s:
    a = '  logic [63:0] dbg6_state;                 // 0x0C4 首错地址'
    assert a in s, 'top decl anchor'
    s = s.replace(a, a + '\n  logic [31:0] dbg7_state, dbg8_state;     // 0x0F4 abs_wr_n / 0x0F8 abs_wr_zero', 1)

    b = '.absmax(absmax_v), .out_bytes(out_bytes_v)'
    i = s.find(b)
    assert i > 0, 'top inst anchor'
    j = s.find(')', i)
    s = s[:j] + ', .dbg_wr_n(dbg7_state), .dbg_wr_zero(dbg8_state)' + s[j:]

    c = '.dbg5_state(dbg5_state),'
    i = s.find(c)
    assert i > 0, 'top ctrl anchor'
    s = s[:i] + '.dbg7_state(dbg7_state), .dbg8_state(dbg8_state), ' + s[i:]
    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
    print('top: wired dbg7/dbg8')
else:
    print('top: already wired')

# ---------- 3) ctrl_regs：加端口 + 0x0F4/0x0F8 只读译码 ----------
P = 'rtl/rtl/ctrl_regs_axi_lite.sv'
s = io.open(P, encoding='utf-8').read()
if 'dbg7_state' not in s:
    a = '  input  logic [31:0] dbg5_state,          // 0x0C0 AXI 错误子码'
    assert a in s, 'ctrl port anchor'
    s = s.replace(a, a + '\n  input  logic [31:0] dbg7_state,          // 0x0F4 abs_wr_n\n  input  logic [31:0] dbg8_state,          // 0x0F8 abs_wr_zero', 1)

    m = re.search(r"8'hC0:\s*rdata\s*<=\s*dbg5_state;", s)
    assert m, 'ctrl decode anchor'
    line_start = s.rfind('\n', 0, m.start()) + 1
    indent = s[line_start:m.start()]
    ins = (indent + "8'hF4: rdata <= dbg7_state;\n"
           + indent + "8'hF8: rdata <= dbg8_state;\n")
    s = s[:line_start] + ins + s[line_start:]
    io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
    print('ctrl_regs: 0x0F4/0x0F8 decoded')
else:
    print('ctrl_regs: already decoded')
