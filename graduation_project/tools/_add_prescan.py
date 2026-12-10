import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
# 1) ??
s=s.replace("  int unsigned p_aps = 1;",
"""  // ?180????? SC ?-?-??? + ?????????????
  int unsigned p_pre_sc = 0;    // +PRE_SC=N ???? N ? SC ???
  int unsigned p_wr_lat = 20;    // +WR_LAT=N out ????????
  logic        sc_req_g, sc_gnt_g, sc_done_g;
  logic [1:0]  sc_tag_g;
  logic [ADDR_W-1:0] sc_addr_g;
  logic [2:0]  sc_ws_g;
  logic [31:0] sc_rlo_g, sc_rhi_g;
  int unsigned p_aps_dummy_unused;
  int unsigned p_aps2 = 1;""")
s=s.replace("  int unsigned p_aps2 = 1;","  int unsigned p_aps2 = 1;")
s=s.replace("  int unsigned p_aps_dummy_unused;","")
# 2) mux ? sc ??????
s=s.replace("    .sc_req(1'b0), .sc_req_tag(2'd0), .sc_addr('0),",
            "    .sc_req(sc_req_g), .sc_req_tag(sc_tag_g), .sc_addr(sc_addr_g),")
s=s.replace("    .sc_wdata_lo('0), .sc_wdata_hi('0), .sc_word_sel('0),\n    .sc_rdata_lo(), .sc_rdata_hi(), .sc_rd_val(), .sc_done(), .sc_gnt(),\n    .sc_rd_val_tag(), .sc_done_tag(),",
            "    .sc_wdata_lo('0), .sc_wdata_hi('0), .sc_word_sel(sc_ws_g),\n    .sc_rdata_lo(sc_rlo_g), .sc_rdata_hi(sc_rhi_g), .sc_rd_val(), .sc_done(sc_done_g), .sc_gnt(sc_gnt_g),\n    .sc_rd_val_tag(), .sc_done_tag(),")
# 3) ???????????
s=s.replace("  assign abs_wr_gnt  = abs_wr_req;\n  assign abs_wr_done = abs_wr_req;",
"""  assign abs_wr_gnt = abs_wr_req;
  // ?180?????? p_wr_lat ?????? AXI B ???
  int unsigned wr_wait = 0;
  logic        wr_pend = 1'b0;
  always @(posedge clk) begin
    if (!rst_n) begin wr_pend <= 1'b0; wr_wait <= 0; end
    else if (abs_wr_req & !wr_pend) begin wr_pend <= 1'b1; wr_wait <= p_wr_lat; end
    else if (wr_pend) begin
      if (wr_wait != 0) wr_wait <= wr_wait - 1;
      else wr_pend <= 1'b0;
    end
  end
  assign abs_wr_done = wr_pend & (wr_wait == 0);""")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("patch1:", "sc_addr_g" in s and "wr_pend" in s)
