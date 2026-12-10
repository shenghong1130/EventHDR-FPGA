import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
n=s.count("logic        out_req_eff;")
s=s.replace("  logic        out_req_eff;\n","")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("removed:", n, "remaining:", s.count("logic        out_req_eff;"))
