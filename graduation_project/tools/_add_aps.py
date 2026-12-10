import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
# 1) APS ???????mux ? aps ??????????????
s=s.replace("  int unsigned ev_beats_done = 0, out_beats_done = 0;",
"""  int unsigned ev_beats_done = 0, out_beats_done = 0;
  int unsigned p_aps = 1;                  // +APS=1 ? APS ????? AXI?? scan ? R ???
  logic        aps_req, aps_valid, aps_last;
  logic [63:0] aps_addr; logic [15:0] aps_bytes;
  logic [DATA_W-1:0] aps_data;""")
s=s.replace("    .aps_rd_req(1'b0), .aps_rd_addr('0), .aps_rd_bytes(16'd0),\n    .aps_rd_data(), .aps_rd_valid(), .aps_rd_last(),",
"    .aps_rd_req(aps_req), .aps_rd_addr(ADDR_W'(aps_addr)), .aps_rd_bytes(aps_bytes),\n    .aps_rd_data(aps_data), .aps_rd_valid(aps_valid), .aps_rd_last(aps_last),")
# 2) OUT ?????????????? CLEAR ? 9.6 MB ???
s=s.replace("repeat (($urandom_range(50,400))) @(posedge clk);","repeat (($urandom_range(0,4))) @(posedge clk);")
s=s.replace("out_beats <= 16;","out_beats <= 256;")
# 3) APS ???
s=s.replace("endmodule","""
  // ==========================================================================
  //  ?176 APS ??????????? LDR ? APS ??? scan ??? R ???
  // ==========================================================================
  int unsigned aps_rd_cnt = 0;
  initial begin
    aps_req = 1'b0; aps_addr = '0; aps_bytes = 16'd0;
    if (p_aps != 0) begin
      wait (rst_n === 1'b1);
      repeat (100) @(posedge clk);
      forever begin
        aps_req   <= 1'b1;
        aps_addr  <= 64'h0000_0000_0200_0000 + 64'(aps_rd_cnt * 3840);
        aps_bytes <= 16'd2400;
        @(posedge clk);
        while (!aps_req) @(posedge clk);
        aps_req <= 1'b0;
        // ??????????valid ????????
        @(posedge clk);
        while (!aps_last) @(posedge clk);
        aps_rd_cnt++;
        repeat (($urandom_range(0,8))) @(posedge clk);
      end
    end
  end
""")
s=s.replace('void\'($value$plusargs("OUT=%d",   p_out));',
            'void\'($value$plusargs("OUT=%d",   p_out));\n    void\'($value$plusargs("APS=%d",   p_aps));')
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("aps+heavywr:", "APS=%d" in s and "aps_rd_req(aps_req)" in s)
