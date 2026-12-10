import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
lines=s.split("\n")
out=[l for l in lines if "LOST=%0d" not in l]
io.open(p,"w",encoding="utf-8",newline="\n").write("\n".join(out))
print("removed summary line:", len(lines)-len(out))
