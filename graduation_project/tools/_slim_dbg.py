import io
# --- top???? 16 ??? VOID ---
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("logic [31:0] ui_pop_cnt, ui_void_cnt, scan_beat_cnt;",
            "logic [15:0] ui_void_cnt;   // ?172 ?????\"?????\"???16 ????")
s=s.replace("  .dbg_pop_cnt(ui_pop_cnt), .dbg_void_cnt(ui_void_cnt), .dbg_scan_beats(scan_beat_cnt),",
            "  .dbg_void_cnt(32'(ui_void_cnt)),")
s=s.replace("""        ui_pop_cnt <= ui_pop_cnt + 32'd1;
        if (!scan_rd_valid) ui_void_cnt <= ui_void_cnt + 32'd1;""",
"""        if (!scan_rd_valid; ui_void_cnt != 16'hFFFF)
          ui_void_cnt <= ui_void_cnt + 16'd1;""")
s=s.replace("      if (scan_rd_valid) scan_beat_cnt <= scan_beat_cnt + 32'd1;\n","")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)

# --- ctrl_regs?? pop/scan ????? ---
q="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(q,encoding="utf-8").read()
import re
c=re.sub(r"  input  logic \[31:0\] dbg_pop_cnt,[^\n]*\n","",c)
c=re.sub(r"  input  logic \[31:0\] dbg_scan_beats,[^\n]*\n","",c)
c=re.sub(r"        12'h130:[^\n]*\n","",c)
c=re.sub(r"        12'h138:[^\n]*\n","",c)
io.open(q,"w",encoding="utf-8",newline="\n").write(c)
print("slim ok:", "ui_pop_cnt" not in s and "dbg_pop_cnt" not in c)
