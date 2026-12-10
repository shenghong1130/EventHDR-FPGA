import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
# ????? br_rd_valid & br_rd_ready????? ready???? mux ? ui_rd_ready
s=s.replace("if (rst_n & ui_rd_valid & ui_rd_ready & !scan_rd_valid) begin",
            "if (rst_n & br_rd_valid & br_rd_ready & !scan_rd_valid) begin")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("fixed:", "br_rd_valid & br_rd_ready & !scan_rd_valid" in s)
