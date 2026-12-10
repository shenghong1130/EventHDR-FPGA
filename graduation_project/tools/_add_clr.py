import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
if "clr_gen" not in s:
    # bridge ????????? br_*
    s=s.replace("""    .wr_req(ui_wr_req), .wr_addr(ui_wr_addr), .wr_beats(ui_wr_beats), .wr_ack(ui_wr_ack),
    .wr_valid(ui_wr_valid), .wr_data(ui_wr_data), .wr_strb(ui_wr_strb),
    .wr_last(ui_wr_last), .wr_ready(ui_wr_ready), .wr_commit(ui_wr_commit),""",
"""    .wr_req(br_wr_req), .wr_addr(br_wr_addr), .wr_beats(br_wr_beats), .wr_ack(br_wr_ack),
    .wr_valid(br_wr_valid), .wr_data(br_wr_data), .wr_strb(br_wr_strb),
    .wr_last(br_wr_last), .wr_ready(br_wr_ready), .wr_commit(br_wr_commit),""")
    # ?? + ???CLEAR ???
    s=s.replace("  int unsigned p_aps = 1;",
"""  // ?177?? UI ???CLEAR??? scan ? UI ?? mig_ui_master ????
  int unsigned p_clr = 1;
  logic        clr_gen;
  logic        br_wr_req, br_wr_valid, br_wr_last, br_wr_ack, br_wr_ready, br_wr_commit;
  logic [ADDR_W-1:0] br_wr_addr;
  logic [7:0]  br_wr_beats;
  logic [DATA_W-1:0] br_wr_data;
  logic [DATA_W/8-1:0] br_wr_strb;
  logic        c_wr_req, c_wr_valid, c_wr_last, c_wr_ack;
  logic [ADDR_W-1:0] c_wr_addr; logic [7:0] c_wr_beats;
  wire sel_clr = (p_clr != 0) & c_wr_req;
  assign br_wr_req   = sel_clr ? c_wr_req   : ui_wr_req;
  assign br_wr_addr  = sel_clr ? c_wr_addr  : ui_wr_addr;
  assign br_wr_beats = sel_clr ? c_wr_beats : ui_wr_beats;
  assign br_wr_valid = sel_clr ? c_wr_valid : ui_wr_valid;
  assign br_wr_data  = sel_clr ? {DATA_W{1'b0}} : ui_wr_data;
  assign br_wr_strb  = sel_clr ? {DATA_W/8{1'b1}} : ui_wr_strb;
  assign br_wr_last  = sel_clr ? c_wr_last  : ui_wr_last;
  assign ui_wr_ack   = sel_clr ? 1'b0 : br_wr_ack;
  assign ui_wr_ready = sel_clr ? 1'b0 : br_wr_ready;
  assign ui_wr_commit= sel_clr ? 1'b0 : br_wr_commit;

  int unsigned p_aps = 1;""")
    # ???
    s=s.replace("endmodule","""
  // ==========================================================================
  //  ?177 CLEAR ??????? 256 ???????? UI ???
  // ==========================================================================
  initial begin
    c_wr_req = 1'b0; c_wr_addr = '0; c_wr_beats = 8'd255; c_wr_valid = 1'b0;
    c_wr_last = 1'b0; clr_gen = 1'b0;
    if (p_clr != 0) begin
      wait (rst_n === 1'b1);
      repeat (300) @(posedge clk);
      forever begin
        // ? 64 KB ?????? CLEAR ??????
        c_wr_addr <= 64'h0000_0000_0500_0000;
        c_wr_beats <= 8'd255;
        c_wr_req  <= 1'b1;
        @(posedge clk);
        while (!c_wr_ack) @(posedge clk);
        c_wr_req <= 1'b0;
        for (int i = 0; i < 256; i++) begin
          c_wr_valid <= 1'b1;
          c_wr_last  <= (i == 255);
          @(posedge clk);
          while (!br_wr_ready) @(posedge clk);
        end
        c_wr_valid <= 1'b0; c_wr_last <= 1'b0;
        repeat (4) @(posedge clk);
      end
    end
  end
endmodule""")
    s=s.replace('void\'($value$plusargs("AXI_LAT=%d", p_axi_lat));',
                'void\'($value$plusargs("AXI_LAT=%d", p_axi_lat));\n    void\'($value$plusargs("CLR=%d", p_clr));')
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("clr gen:", "sel_clr" in s)
