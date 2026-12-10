import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("  assign axi_arready = ~ar_busy_w;\n","")
s=s.replace("  wire  ar_busy_w = r_wait | r_busy;",
            "  wire  ar_busy_w = r_wait | r_busy;\n  assign axi_arready = ~ar_busy_w;")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("moved")
