import io,re
# top: mux ? scan_rd_ready?scan ????????? valid
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("if (scan_rd_valid && scan_rd_ready) scan_beat_cnt","if (scan_rd_valid) scan_beat_cnt")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("top scan_ready fixed:", "scan_rd_ready" not in s)

# ctrl_regs: ????????
q="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(q,encoding="utf-8").read()
if "input  logic [31:0] dbg_pop_cnt" not in c:
    c=re.sub(r"(input\s+logic\s+\[31:0\]\s+dbg_ui_snap\s*,[^\n]*\n)",
             r"\1  input  logic [31:0] dbg_pop_cnt,      // 0x130 ??????\n"
             r"  input  logic [31:0] dbg_void_cnt,     // 0x134 ?????? scan?????\n"
             r"  input  logic [31:0] dbg_scan_beats,   // 0x138 scan ????\n", c, count=1)
    io.open(q,"w",encoding="utf-8",newline="\n").write(c)
print("ctrl ports:", "input  logic [31:0] dbg_pop_cnt" in c)
