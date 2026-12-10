import io,re
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
# ?? drain_snap ???????????????????
s=s.replace("""  .dbg_scan_beats(scan_beat_cnt), .dbg_drain_snap(drain_snap),""","""  .dbg_scan_beats(scan_beat_cnt),""")
s=re.sub(r"      // ??????.*?end\n\n", "", s, flags=re.S)
s=s.replace("logic [31:0] ui_pop_cnt, ui_void_cnt, scan_beat_cnt, drain_snap, drain_stall_cnt;",
            "logic [31:0] ui_pop_cnt, ui_void_cnt, scan_beat_cnt;")
# ?????????roi_x0 ???
s=s.replace("  logic [15:0] roi_x0, roi_y0;",
"""  // ??172???/????????
  logic [31:0] ui_pop_cnt, ui_void_cnt, scan_beat_cnt;
  logic [15:0] roi_x0, roi_y0;""",1)
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("simplified; decl=%s" % ("logic [31:0] ui_pop_cnt" in s))

# ctrl_regs?????? + 0x130/134/138 ???
q="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(q,encoding="utf-8").read()
c=c.replace("""  input  logic [31:0] dbg_ui_snap,         // 0x260 ???? {asked[15:0], seen[15:0]}""",
"""  input  logic [31:0] dbg_ui_snap,         // 0x260 ???? {asked[15:0], seen[15:0]}
  input  logic [31:0] dbg_pop_cnt,         // 0x130 ???????
  input  logic [31:0] dbg_void_cnt,        // 0x134 ?????? scan ????????
  input  logic [31:0] dbg_scan_beats,      // 0x138 scan ??????""")
c=c.replace("""        12'h12C:                 s_axi_rdata <= 32'h5A5A_0001;   // ??????""",
"""        12'h12C:                 s_axi_rdata <= 32'h5A5A_0001;   // ??????
        12'h130:                 s_axi_rdata <= dbg_pop_cnt;
        12'h134:                 s_axi_rdata <= dbg_void_cnt;
        12'h138:                 s_axi_rdata <= dbg_scan_beats;""")
io.open(q,"w",encoding="utf-8",newline="\n").write(c)
print("ctrl_regs patched: %s" % ("dbg_void_cnt" in c))
