# 新增只读调试寄存器 0x0B4：量化器/scan 相的内部状态（上板定位 T_SCANQUANT 卡点）
import io

# ---------- 1) ctrl_regs_axi_lite.sv：加端口与读译码 ----------
P1 = 'rtl/rtl/ctrl_regs_axi_lite.sv'
s = io.open(P1, encoding='utf-8').read()

old_port = "  input  logic [31:0] dbg_state,           // 0x0B0 只读调试寄存器（内部状态汇总，上板定位用）"
assert old_port in s, 'port anchor miss'
s = s.replace(old_port, old_port + "\n  input  logic [31:0] dbg2_state,          // 0x0B4 只读调试寄存器 #2（量化器/scan 相）")

old_case = "        12'h0B0:                 s_axi_rdata <= dbg_state;   // 调试：内部状态（只读）"
assert old_case in s, 'case anchor miss'
s = s.replace(old_case, old_case + "\n        12'h0B4:                 s_axi_rdata <= dbg2_state;  // 调试 #2：量化器/scan 相（只读）")

io.open(P1, 'w', encoding='utf-8', newline='').write(s)
print('ctrl_regs: dbg2 added')

# ---------- 2) top：声明 + 接线 + 赋值 ----------
P2 = 'rtl/rtl/efhi_preprocess_top.sv'
t = io.open(P2, encoding='utf-8').read()

t = t.replace("logic [31:0] dbg_state;                  // 0x0B0 调试寄存器（赋值见文件末尾）",
              "logic [31:0] dbg_state;                  // 0x0B0 调试寄存器（赋值见文件末尾）\n"
              "logic [31:0] dbg2_state;                 // 0x0B4 调试寄存器 #2（量化器/scan 相）", 1)

t = t.replace("  .dbg_state(dbg_state),", "  .dbg_state(dbg_state),\n  .dbg2_state(dbg2_state),", 1)

anchor = "  assign dbg_state = {15'b0,"
i = t.find(anchor)
assert i > 0, 'dbg_state assign miss'
j = t.find(';', i) + 1

add = (
"\n\n  // 0x0B4：量化器（absmax_quant）与 scan 相内部状态 —— 用于区分\"量化器饿死\"与\"scan 侧没释放\"\n"
"  //   [2:0] abs.state  [3] scan_busy  [4] quant_busy  [5] out_owner_empty\n"
"  //   [6] scan_rd_req [7] abs_wr_req  [8] abs_wr_gnt  [9] abs.rd_pending\n"
"  //   [10] abs.wr_pending  [11] abs.req_hold  [15:12] abs.rd_cnt[3:0]\n"
"  //   [19:16] abs.wr_cnt[3:0]  [23:20] abs.rq_out  [27:24] abs.rb_cnt\n"
"  assign dbg2_state = {\n"
"    2'b0,\n"
"    u_absmax_quant.rb_cnt,\n"
"    u_absmax_quant.rq_out,\n"
"    u_absmax_quant.wr_cnt[3:0],\n"
"    u_absmax_quant.rd_cnt[3:0],\n"
"    u_absmax_quant.req_hold,\n"
"    u_absmax_quant.wr_pending,\n"
"    u_absmax_quant.rd_pending,\n"
"    abs_wr_gnt,\n"
"    abs_wr_req,\n"
"    scan_rd_req,\n"
"    out_owner_empty,\n"
"    quant_busy,\n"
"    scan_busy,\n"
"    u_absmax_quant.state\n"
"  };")

t = t[:j] + add + t[j:]
io.open(P2, 'w', encoding='utf-8', newline='').write(t)
print('top: dbg2 wired')
