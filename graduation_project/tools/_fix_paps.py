import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("  int unsigned p_aps2 = 1;","  int unsigned p_aps = 1;\n  int unsigned p_aps2 = 1;")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("ok")
