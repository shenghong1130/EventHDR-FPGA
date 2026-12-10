import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
if "SCAN_BEATS=%0d" not in s:
    head, sep, tail = s.rpartition("    $finish;")
    s = head + '    $display("[ui] ?mux ???SCAN_BEATS=%0d (?? %0d) %s", scan_beats, p_beats, (scan_beats == p_beats) ? "OK" : "???");\n' + sep + tail
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("display added:", "SCAN_BEATS=%0d" in s)
