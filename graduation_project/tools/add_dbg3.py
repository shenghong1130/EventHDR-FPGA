# 增加只读调试寄存器 0x0B8 / 0x0BC，并在 TB 的 done 处打印 dbg（对照实验）
#   0x0B8 : abs.rd_cnt[31:0]                    实收拍数（应为 300000）
#   0x0BC : {abs.iss_cnt[15:0], ifq_cnt[3:0], wr_fifo_cnt[4:0], 7'b0}
import io

# ---------- 1) ctrl_regs：端口 + 读译码 ----------
P1 = 'rtl/rtl/ctrl_regs_axi_lite.sv'
s = io.open(P1, encoding='utf-8').read()

a = "  input  logic [31:0] dbg2_state,          // 0x0B4 只读调试寄存器 #2（量化器/scan 相）"
assert a in s, 'port anchor'
s = s.replace(a, a +
  "\n  input  logic [31:0] dbg3_state,          // 0x0B8 只读调试寄存器 #3（量化器实收拍数）"
  "\n  input  logic [31:0] dbg4_state,          // 0x0BC 只读调试寄存器 #4（已发拍数 / 在途占用）")

b = "        12'h0B4:                 s_axi_rdata <= dbg2_state;  // 调试 #2：量化器/scan 相（只读）"
assert b in s, 'case anchor'
s = s.replace(b, b +
  "\n        12'h0B8:                 s_axi_rdata <= dbg3_state;  // 调试 #3：abs.rd_cnt（实收拍数）"
  "\n        12'h0BC:                 s_axi_rdata <= dbg4_state;  // 调试 #4：abs.iss_cnt / ifq / wr_fifo")

io.open(P1, 'w', encoding='utf-8', newline='').write(s)
print('ctrl_regs: dbg3/dbg4 added')

# ---------- 2) top：声明 + 接线 + 赋值 ----------
P2 = 'rtl/rtl/efhi_preprocess_top.sv'
t = io.open(P2, encoding='utf-8').read()

t = t.replace("logic [31:0] dbg2_state;                 // 0x0B4 调试寄存器 #2（量化器/scan 相）",
              "logic [31:0] dbg2_state;                 // 0x0B4 调试寄存器 #2（量化器/scan 相）\n"
              "logic [31:0] dbg3_state;                 // 0x0B8 调试寄存器 #3（abs.rd_cnt）\n"
              "logic [31:0] dbg4_state;                 // 0x0BC 调试寄存器 #4（abs.iss_cnt / ifq）", 1)

t = t.replace("  .dbg2_state(dbg2_state),",
              "  .dbg2_state(dbg2_state),\n  .dbg3_state(dbg3_state),\n  .dbg4_state(dbg4_state),", 1)

anchor = "  assign dbg2_state = {"
i = t.find(anchor)
assert i > 0, 'dbg2 assign miss'
j = t.find(';', i) + 1

add = (
"\n\n  // 0x0B8：量化器实收拍数（正常应等于 total_beats = elem_count/8 = 300000）\n"
"  assign dbg3_state = u_absmax_quant.rd_cnt;\n"
"  // 0x0BC：[15:0] abs.iss_cnt[15:0]（已发起拍数）  [19:16] mux.ifq_cnt  [24:20] mux.wr_fifo_cnt\n"
"  assign dbg4_state = {7'b0, u_axi_mux.wr_fifo_cnt, u_axi_mux.ifq_cnt, u_absmax_quant.iss_cnt[15:0]};")

t = t[:j] + add + t[j:]
io.open(P2, 'w', encoding='utf-8', newline='').write(t)
print('top: dbg3/dbg4 wired')

# ---------- 3) TB：done 处打印 dbg（对照实验 B） ----------
P3 = 'rtl/tb/tb_efhi_preprocess.sv'
u = io.open(P3, encoding='utf-8').read()
mark = '[tb] done irq @'
i = u.find(mark)
assert i > 0, 'done anchor'
# 找到该 $display 语句结束
st = u.rfind('$display(', 0, i)
en = u.find(';', i) + 1

add2 = (
"\n      $display(\"[tb] dbg@done: dbg0=%h dbg2=%h dbg3(rd_cnt)=%0d dbg4(iss_cnt=%0d ifq=%0d wrfifo=%0d)\",\n"
"               dut.dbg_state, dut.dbg2_state, dut.dbg3_state,\n"
"               (dut.dbg4_state & 32'hFFFF), ((dut.dbg4_state >> 16) & 32'hF),\n"
"               ((dut.dbg4_state >> 20) & 32'h1F));")

if 'dbg@done' not in u:
    u = u[:en] + add2 + u[en:]
    io.open(P3, 'w', encoding='utf-8', newline='').write(u)
    print('TB: dbg@done probe added')
else:
    print('TB: already has dbg@done')
