import io
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("if (!scan_rd_valid; ui_void_cnt != 16'hFFFF)","if (!scan_rd_valid & (ui_void_cnt != 16'hFFFF))")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("fixed")
