import io
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
# ?????????? dbg3_state ????????????
s=s.replace("  logic [31:0] last_req_beats;",
"""  logic [31:0] abs_total_beats, abs_iss_cnt, abs_flags;
  logic [31:0] last_req_beats;""")
s=s.replace("  assign dbg3_state = u_absmax_quant.rd_cnt;",
"""  assign dbg3_state = u_absmax_quant.rd_cnt;
  // ??181??????????????? _f.bit ?? ASKED==SEEN?VOID=0?
  assign abs_total_beats = u_absmax_quant.total_beats;
  assign abs_iss_cnt     = u_absmax_quant.iss_cnt;
  assign abs_flags       = {26'b0, u_absmax_quant.state[2:0], u_absmax_quant.rd_pending, u_absmax_quant.rq_out};""")
s=s.replace("  .dbg_last_beats(last_req_beats), .dbg_last_addr(last_req_addr),",
            "  .dbg_last_beats(abs_total_beats), .dbg_last_addr(abs_iss_cnt), .dbg_abs_flags(abs_flags),")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)

q="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(q,encoding="utf-8").read()
if "dbg_abs_flags" not in c:
    c=c.replace("  input  logic [31:0] dbg_last_addr,",
                "  input  logic [31:0] dbg_last_addr,\n  input  logic [31:0] dbg_abs_flags,   // 0x144 {state,rd_pending,rq_out}")
    c=c.replace("        12'h140:                 s_axi_rdata <= dbg_last_addr;",
                "        12'h140:                 s_axi_rdata <= dbg_last_addr;\n        12'h144:                 s_axi_rdata <= dbg_abs_flags;")
    io.open(q,"w",encoding="utf-8",newline="\n").write(c)
print("ok:", "abs_total_beats" in s and "dbg_abs_flags" in c)
