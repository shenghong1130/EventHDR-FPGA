import io
s=io.open("rtl/tb/tb_ui_path.sv",encoding="utf-8").read()
s=s.replace("module tb_ui_path;","module tb_ui_conc;")

# 1) ????
s=s.replace("  logic        stall;",
"""  logic        stall;

  // ---------------- ?173 ????EV ? + OUT ? + ?? AXI slave?
  int unsigned p_ev  = 1;      // +EV=1 ? EV ???
  int unsigned p_out = 1;      // +OUT=1 ? OUT ???
  int unsigned ev_beats_done = 0, out_beats_done = 0;
  logic        ev_req, ev_ack, ev_valid, ev_last, ev_ready;
  logic [63:0] ev_addr; logic [31:0] ev_beats;
  logic [DATA_W-1:0] ev_data;
  logic        out_req, out_gnt, out_done;
  logic [63:0] out_addr; logic [15:0] out_beats;
  logic [DATA_W-1:0] out_data; logic [DATA_W/8-1:0] out_strb;
  // AXI ???mux -> slave?
  logic [ID_W-1:0] axi_awid, axi_bid, axi_arid, axi_rid;
  logic [ADDR_W-1:0] axi_awaddr, axi_araddr;
  logic [7:0] axi_awlen, axi_arlen;
  logic [2:0] axi_awsize, axi_arsize;
  logic [1:0] axi_awburst, axi_arburst, axi_bresp, axi_rresp;
  logic axi_awvalid, axi_awready, axi_wvalid, axi_wready, axi_wlast, axi_bvalid, axi_bready;
  logic axi_arvalid, axi_arready, axi_rvalid, axi_rlast, axi_rready;
  logic [DATA_W-1:0] axi_wdata, axi_rdata;
  logic [DATA_W/8-1:0] axi_wstrb;""")

# 2) mux ? EV / AXI ??"??"??????
s=s.replace("""    .ev_rd_req(1'b0), .ev_rd_ack(), .ev_rd_addr('0), .ev_rd_beats(32'd0),
    .ev_rd_data(), .ev_rd_valid(), .ev_rd_last(), .ev_rd_ready(1'b1),""",
"""    .ev_rd_req(ev_req), .ev_rd_ack(ev_ack), .ev_rd_addr(ADDR_W'(ev_addr)), .ev_rd_beats(ev_beats),
    .ev_rd_data(ev_data), .ev_rd_valid(ev_valid), .ev_rd_last(ev_last), .ev_rd_ready(ev_ready),""")
s=s.replace("""    .out_wr_req(1'b0), .out_wr_addr('0), .out_wr_data('0), .out_wr_strb('0),
    .out_wr_beats(8'd0), .out_wr_zero(1'b0), .out_wr_gnt(), .out_wr_done(),""",
"""    .out_wr_req(out_req), .out_wr_addr(ADDR_W'(out_addr)), .out_wr_data(out_data),
    .out_wr_strb(out_strb), .out_wr_beats(8'(out_beats)), .out_wr_zero(1'b0),
    .out_wr_gnt(out_gnt), .out_wr_done(out_done),""")
s=s.replace("""    .m_axi_awid(), .m_axi_awaddr(), .m_axi_awlen(), .m_axi_awsize(), .m_axi_awburst(),
    .m_axi_awvalid(), .m_axi_awready(1'b0),
    .m_axi_wdata(), .m_axi_wstrb(), .m_axi_wlast(), .m_axi_wvalid(), .m_axi_wready(1'b0),
    .m_axi_bid(ID_W'(0)), .m_axi_bresp(2'b00), .m_axi_bvalid(1'b0), .m_axi_bready(),
    .m_axi_arid(), .m_axi_araddr(), .m_axi_arlen(), .m_axi_arsize(), .m_axi_arburst(),
    .m_axi_arvalid(), .m_axi_arready(1'b0),
    .m_axi_rid(ID_W'(0)), .m_axi_rdata('0), .m_axi_rresp(2'b00),
    .m_axi_rlast(1'b0), .m_axi_rvalid(1'b0), .m_axi_rready(),""",
"""    .m_axi_awid(axi_awid), .m_axi_awaddr(axi_awaddr), .m_axi_awlen(axi_awlen),
    .m_axi_awsize(axi_awsize), .m_axi_awburst(axi_awburst),
    .m_axi_awvalid(axi_awvalid), .m_axi_awready(axi_awready),
    .m_axi_wdata(axi_wdata), .m_axi_wstrb(axi_wstrb), .m_axi_wlast(axi_wlast),
    .m_axi_wvalid(axi_wvalid), .m_axi_wready(axi_wready),
    .m_axi_bid(axi_bid), .m_axi_bresp(axi_bresp), .m_axi_bvalid(axi_bvalid), .m_axi_bready(axi_bready),
    .m_axi_arid(axi_arid), .m_axi_araddr(axi_araddr), .m_axi_arlen(axi_arlen),
    .m_axi_arsize(axi_arsize), .m_axi_arburst(axi_arburst),
    .m_axi_arvalid(axi_arvalid), .m_axi_arready(axi_arready),
    .m_axi_rid(axi_rid), .m_axi_rdata(axi_rdata), .m_axi_rresp(axi_rresp),
    .m_axi_rlast(axi_rlast), .m_axi_rvalid(axi_rvalid), .m_axi_rready(axi_rready),""")
io.open("rtl/tb/tb_ui_conc.sv","w",encoding="utf-8",newline="\n").write(s)
print("conc tb written; ev=%s axi=%s" % ("ev_rd_req(ev_req)" in s, "axi_awaddr" in s))
