import io

# top: 声明 + 接 absmax + 送 ctrl_regs
P = 'rtl/rtl/efhi_preprocess_top.sv'
s = io.open(P, encoding='utf-8').read()
assert 'dbg9_state' not in s, 'already applied'

a = '  logic [31:0] dbg7_state;                 // 0x0C8 首错方向'
assert a in s, 'decl anchor'
s = s.replace(a, a + '\n  logic [31:0] dbg9_state, dbgA_state;     // 0x0F4 abs_wr_n / 0x0F8 abs_wr_zero', 1)

b = '.absmax(absmax_v), .out_bytes(out_bytes_v)'
i = s.find(b)
assert i > 0, 'absmax inst anchor'
s = s[:i + len(b)] + ', .dbg_wr_n(dbg9_state), .dbg_wr_zero(dbgA_state)' + s[i + len(b):]

c = '.dbg7_state(dbg7_state),'
i = s.find(c)
assert i > 0, 'ctrl inst anchor'
s = s[:i] + '.dbg9_state(dbg9_state), .dbgA_state(dbgA_state), ' + s[i:]
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('top: dbg9/dbgA wired')

# ctrl_regs: 端口 + 0x0F4/0x0F8 译码
P = 'rtl/rtl/ctrl_regs_axi_lite.sv'
s = io.open(P, encoding='utf-8').read()
assert 'dbg9_state' not in s, 'ctrl already applied'

p = '  input  logic [31:0] dbg7_state,          // 0x0CC 首错方向'
assert p in s, 'ctrl port anchor'
s = s.replace(p, p + '\n  input  logic [31:0] dbg9_state,          // 0x0F4 abs_wr_n\n  input  logic [31:0] dbgA_state,          // 0x0F8 abs_wr_zero', 1)

d = "12'h0CC:                 s_axi_rdata <= dbg7_state;        // 首错方向"
assert d in s, 'ctrl decode anchor'
i = s.find(d)
line_start = s.rfind('\n', 0, i) + 1
indent = s[line_start:i]
ins = (indent + "12'h0F4:                 s_axi_rdata <= dbg9_state;        // abs_wr_n\n"
       + indent + "12'h0F8:                 s_axi_rdata <= dbgA_state;        // abs_wr_zero\n")
s = s[:line_start] + ins + s[line_start:]
io.open(P, 'w', encoding='utf-8', newline='\n').write(s)
print('ctrl_regs: 0x0F4/0x0F8 decoded')
