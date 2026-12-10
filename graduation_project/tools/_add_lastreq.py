import io
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("  logic [15:0] drain_snap2;",
"""  logic [15:0] drain_snap2;
  logic [31:0] last_req_beats;   // 0x13C ???? scan ??? beats
  logic [31:0] last_req_addr;    // 0x140 ???? scan ??????? 32 ??""")
s=s.replace("      drain_snap2 <= {3'b0, tstate[2:0], quant_busy, pend_v, drain_ok, u_absmax_quant.busy};",
"""      drain_snap2 <= {3'b0, tstate[2:0], quant_busy, pend_v, drain_ok, u_absmax_quant.busy};
      // ??179??"???? scan ??"? beats/addr????????
      if (scan_rd_req & scan_rd_ack) begin
        last_req_beats <= {12'b0, scan_rd_beats};
        last_req_addr  <= scan_rd_addr[31:0];
      end""")
s=s.replace("  .dbg_drain_snap(32'(drain_snap2)),",
            "  .dbg_drain_snap(32'(drain_snap2)), .dbg_last_beats(last_req_beats), .dbg_last_addr(last_req_addr),")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)

q="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(q,encoding="utf-8").read()
if "dbg_last_beats" not in c:
    c=c.replace("  input  logic [31:0] dbg_drain_snap,",
"""  input  logic [31:0] dbg_drain_snap,
  input  logic [31:0] dbg_last_beats,      // 0x13C ???? scan ?? beats
  input  logic [31:0] dbg_last_addr,       // 0x140 ???? scan ????""")
    c=c.replace("        12'h138:                 s_axi_rdata <= dbg_drain_snap;",
"""        12'h138:                 s_axi_rdata <= dbg_drain_snap;
        12'h13C:                 s_axi_rdata <= dbg_last_beats;
        12'h140:                 s_axi_rdata <= dbg_last_addr;""")
    io.open(q,"w",encoding="utf-8",newline="\n").write(c)
print("ok:", "dbg_last_beats" in c and "last_req_beats" in s)
