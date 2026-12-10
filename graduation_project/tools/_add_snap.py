import io
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
# 1) ???ack ??? + ?????
s=s.replace("  logic [15:0] ui_void_cnt;",
"""  logic [15:0] ui_void_cnt;
  logic        ui_ack_d;        // ui_rd_ack ?????????? ASKED ???
  logic [15:0] drain_snap2;     // {tstate,quant_busy,pend_v,drain_ok,abs_busy}""")
# 2) ASKED ????
s=s.replace("      if (ui_rd_ack)                  ui_asked_beats <= ui_asked_beats + 32'(ui_rd_beats) + 32'd1;",
"""      ui_ack_d <= ui_rd_ack;
      if (ui_rd_ack & ~ui_ack_d)      ui_asked_beats <= ui_asked_beats + 32'(ui_rd_beats) + 32'd1;""")
# 3) VOID ???????absmax_quant.busy?
s=s.replace("""      if (ui_rd_valid && ui_rd_ready) begin
        if (!scan_rd_valid & (ui_void_cnt != 16'hFFFF))
          ui_void_cnt <= ui_void_cnt + 16'd1;
      end""",
"""      // ???????absmax_quant.busy???"????? scan"??? SC/LDR ??????
      if (ui_rd_valid && ui_rd_ready && u_absmax_quant.busy) begin
        if (!scan_rd_valid & (ui_void_cnt != 16'hFFFF))
          ui_void_cnt <= ui_void_cnt + 16'd1;
      end
      drain_snap2 <= {3'b0, tstate[2:0], quant_busy, pend_v, drain_ok, u_absmax_quant.busy};""")
# 4) ?? ctrl_regs 0x138
s=s.replace("  .dbg_void_cnt(32'(ui_void_cnt)),",
            "  .dbg_void_cnt(32'(ui_void_cnt)), .dbg_drain_snap(32'(drain_snap2)),")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)

q="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(q,encoding="utf-8").read()
if "dbg_drain_snap" not in c:
    c=c.replace("  input  logic [31:0] dbg_void_cnt,",
                "  input  logic [31:0] dbg_void_cnt,\n  input  logic [31:0] dbg_drain_snap,   // 0x138 ??????")
    c=c.replace("        12'h134:                 s_axi_rdata <= dbg_void_cnt;",
                "        12'h134:                 s_axi_rdata <= dbg_void_cnt;\n        12'h138:                 s_axi_rdata <= dbg_drain_snap;")
    io.open(q,"w",encoding="utf-8",newline="\n").write(c)
print("patched:", "drain_snap2" in s and "dbg_drain_snap" in c)
