import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
if "sc_req_g = 1'b0;" not in s:
    # ??? + ???? SC ????
    s=s.replace("    scan_start <= 1'b1;",
"""    // ??180?????? N ? SC ???????? EV ????-?-??
    sc_req_g = 1'b0; sc_tag_g = 2'd0; sc_addr_g = '0; sc_ws_g = 3'd0;
    if (p_pre_sc != 0) begin
      $display("[ui] pre-scan SC x%0d ...", p_pre_sc);
      repeat (p_pre_sc) begin
        @(posedge clk);
        sc_req_g  <= 1'b1;
        sc_addr_g <= 64'h0000_0000_0500_0000;
        sc_tag_g  <= 2'd0;
        sc_ws_g   <= 3'd0;
        @(posedge clk);
        while (!sc_gnt_g) @(posedge clk);
        sc_req_g <= 1'b0;
        while (!sc_done_g) @(posedge clk);
        repeat (2) @(posedge clk);
      end
      $display("[ui] pre-scan done");
    end
    scan_start <= 1'b1;""",1)
    s=s.replace('void\'($value$plusargs("CLR=%d", p_clr));',
                'void\'($value$plusargs("CLR=%d", p_clr));\n    void\'($value$plusargs("PRE_SC=%d", p_pre_sc));\n    void\'($value$plusargs("WR_LAT=%d", p_wr_lat));')
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("gen:", "pre-scan SC" in s)
