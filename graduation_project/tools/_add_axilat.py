import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
# ??
s=s.replace("  logic [7:0]  r_left = 8'd0;",
"""  int unsigned p_axi_lat = 0;      // +AXI_LAT=<clk> ?? PS HP0 ???
  int unsigned lat_cnt = 0;
  logic        r_wait = 1'b0;
  logic [7:0]  r_left = 8'd0;""")
# AR ??????????
s=s.replace("  assign axi_arready = 1'b1;","  assign axi_arready = ~(r_wait | r_busy);")
# AR ?? -> ???? -> ? R
s=s.replace("""      if (axi_arvalid & axi_arready) begin
        r_left <= axi_arlen; r_busy <= 1'b1;
      end""",
"""      if (axi_arvalid & axi_arready) begin
        r_left <= axi_arlen; lat_cnt <= p_axi_lat; r_wait <= 1'b1;
      end else if (r_wait) begin
        if (lat_cnt != 0) lat_cnt <= lat_cnt - 1;
        else begin r_wait <= 1'b0; r_busy <= 1'b1; end
      end""")
s=s.replace("      axi_bvalid <= 1'b0; r_left <= 8'd0; r_busy <= 1'b0; w_left <= 8'd0;",
            "      axi_bvalid <= 1'b0; r_left <= 8'd0; r_busy <= 1'b0; w_left <= 8'd0;\n      r_wait <= 1'b0; lat_cnt <= 0;")
s=s.replace('void\'($value$plusargs("APS=%d",   p_aps));',
            'void\'($value$plusargs("APS=%d",   p_aps));\n    void\'($value$plusargs("AXI_LAT=%d", p_axi_lat));')
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("axi_lat:", "AXI_LAT=%d" in s and "r_wait" in s)
