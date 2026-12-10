import io
p="rtl/tb/tb_ui_path.sv"
s=io.open(p,encoding="utf-8").read()
# 1) ??? app_wdf_mask ??????? bridge ?????
s=s.replace("  assign app_hi_pri   = 1'b0;\n  assign app_wdf_mask = '0;","  assign app_hi_pri = 1'b0;")
# 2) bridge ? UI ????? + ? init_calib + app_wdf_mask
s=s.replace("""    .ui_clk(ui_clk), .ui_rst_n(ui_rst_n),""",
            """    .clk_ui(ui_clk), .reset_ui_n(ui_rst_n), .init_calib_complete(calib_done),""")
s=s.replace("""    .app_wdf_rdy(app_wdf_rdy),""",
            """    .app_wdf_rdy(app_wdf_rdy), .app_wdf_mask(app_wdf_mask),""")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("patched")
