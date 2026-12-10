import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
if "scan_beats" not in s:
    s=s.replace("  int unsigned asked_beats = 0;",
"""  // ?174?mux ???scan ?????????? 0x138 SCAN_BEATS ???
  int unsigned scan_beats = 0;
  always @(posedge clk) if (rst_n & scan_rd_valid) scan_beats <= scan_beats + 1;

  int unsigned asked_beats = 0;""")
    s=s.replace('''    $display("[ui] === ?? === ASKED=%0d SEEN=%0d ??=%0d ????=%0d",
             asked_beats, seen_beats, p_beats, rev_cnt);''',
'''    $display("[ui] === ?? === ASKED=%0d SEEN=%0d SCAN_BEATS=%0d ??=%0d ????=%0d",
             asked_beats, seen_beats, scan_beats, p_beats, rev_cnt);
    if (asked_beats == p_beats & seen_beats == p_beats & scan_beats < p_beats)
      $display("[ui] ????????? scan ?? %0d ??mux native ?????", p_beats - scan_beats);''')
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("scan_beats added:", "SCAN_BEATS" in s)
