import io
# top???????? ctrl_regs
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace(".dbg_ui_asked(ui_asked_beats), .dbg_ui_seen(ui_seen_beats),",
            ".dbg_ui_asked(ui_asked_beats), .dbg_ui_seen(ui_seen_beats),\n  .dbg_pop_cnt(ui_pop_cnt), .dbg_void_cnt(ui_void_cnt), .dbg_scan_beats(scan_beat_cnt),")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("top port conn:", "dbg_void_cnt" in s)

# ctrl_regs??? + ???
q="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(q,encoding="utf-8").read()
c=c.replace("  input  logic [31:0] dbg_ui_snap,         // 0x260 ???? {asked[15:0], seen[15:0]}",
 "  input  logic [31:0] dbg_ui_snap,         // 0x260 ???? {asked[15:0], seen[15:0]}\n"
 "  input  logic [31:0] dbg_pop_cnt,         // 0x130 ??????\n"
 "  input  logic [31:0] dbg_void_cnt,        // 0x134 ?????? scan?????\n"
 "  input  logic [31:0] dbg_scan_beats,      // 0x138 scan ????")
c=c.replace("        12'h12C:                 s_axi_rdata <= 32'h5A5A_0001;   // ??????",
 "        12'h12C:                 s_axi_rdata <= 32'h5A5A_0001;   // ??????\n"
 "        12'h130:                 s_axi_rdata <= dbg_pop_cnt;\n"
 "        12'h134:                 s_axi_rdata <= dbg_void_cnt;\n"
 "        12'h138:                 s_axi_rdata <= dbg_scan_beats;")
io.open(q,"w",encoding="utf-8",newline="\n").write(c)
print("ctrl: ports+decode:", "dbg_void_cnt" in c and "12'h134" in c)
