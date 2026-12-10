import io
p="rtl/tb/tb_ui_path.sv"
s=io.open(p,encoding="utf-8").read()
# ????"????"????br_rd_valid & br_rd_ready????? mux ???? ready
s=s.replace("if (ui_rd_valid & ui_rd_ready) seen_beats <= seen_beats + 1;",
            "if (br_rd_valid & br_rd_ready) seen_beats <= seen_beats + 1;")
s=s.replace("if (ui_rd_valid && ui_rd_ready) seen_beats <= seen_beats + 1;",
            "if (br_rd_valid && br_rd_ready) seen_beats <= seen_beats + 1;")
# ??? SEEN>?? ??
s=s.replace("""    else if (asked_beats == p_beats && seen_beats < p_beats)""",
"""    else if (asked_beats == p_beats && seen_beats > p_beats)
      $display("[ui] TEST_FAIL: ?? %0d ??SEEN > ???", seen_beats - p_beats);
    else if (asked_beats == p_beats && seen_beats < p_beats)""")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("counter fixed")
