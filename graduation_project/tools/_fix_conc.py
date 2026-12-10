import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("if (axi_arvalid; axi_arready)","if (axi_arvalid & axi_arready)")
s=s.replace("if (axi_wvalid; axi_wready; axi_wlast)","if (axi_wvalid & axi_wready & axi_wlast)")
s=s.replace("if (axi_wvalid; axi_wready)","if (axi_wvalid & axi_wready)")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
import re
bad=[l for l in s.split("\n") if "; axi_" in l or " ; axi" in l]
print("remaining bad:", bad[:3])
