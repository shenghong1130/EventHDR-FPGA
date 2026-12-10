import io
p="rtl/tb/tb_ui_path.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("if (br_rd_valid; br_rd_ready)","if (br_rd_valid & br_rd_ready)")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("fixed")
