import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
if not s.rstrip().endswith("endmodule"):
    s=s.rstrip()+"\nendmodule\n"
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("endmodule ok:", s.strip().endswith("endmodule"))
