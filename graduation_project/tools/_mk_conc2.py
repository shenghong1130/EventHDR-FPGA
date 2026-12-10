import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
add = r"""
  // ==========================================================================
  //  ?173 ?? AXI slave????????????? mux ? AXI ???????
  // ==========================================================================
  assign axi_awready = 1'b1;
  assign axi_wready  = 1'b1;
  assign axi_arready = 1'b1;
  assign axi_bresp   = 2'b00;
  assign axi_rresp   = 2'b00;
  assign axi_bid     = axi_awid;
  assign axi_rid     = axi_arid;

  logic [7:0]  r_left = 8'd0;
  logic        r_busy = 1'b0;
  logic [7:0]  w_left = 8'd0;

  always @(posedge clk) begin
    if (!rst_n) begin
      axi_rvalid <= 1'b0; axi_rlast <= 1'b0; axi_rdata <= '0;
      axi_bvalid <= 1'b0; r_left <= 8'd0; r_busy <= 1'b0; w_left <= 8'd0;
    end else begin
      // ---- R ????? AR ?? (arlen+1) ?
      if (axi_arvalid; axi_arready) begin
        r_left <= axi_arlen; r_busy <= 1'b1;
      end
      if (r_busy) begin
        axi_rvalid <= 1'b1;
        axi_rdata  <= {DATA_W{1'b0}} | 32'hE7E7_0000 | {DATA_W-32{1'b0}};
        axi_rlast  <= (r_left == 8'd0);
        if (axi_rready) begin
          if (r_left == 8'd0) begin r_busy <= 1'b0; axi_rvalid <= 1'b0; axi_rlast <= 1'b0; end
          else r_left <= r_left - 8'd1;
        end
      end else begin
        axi_rvalid <= 1'b0; axi_rlast <= 1'b0;
      end

      // ---- B ???? W ???????? B
      if (axi_wvalid && axi_wready && axi_wlast) w_left <= 8'd1;
      if (w_left != 8'd0) begin
        axi_bvalid <= 1'b1;
        if (axi_bready) begin axi_bvalid <= 1'b0; w_left <= 8'd0; end
      end
    end
  end

  // ==========================================================================
  //  ?173 EV ??????? 8 ?????????
  // ==========================================================================
  int unsigned ev_rd_cnt = 0;
  initial begin
    ev_req = 1'b0; ev_addr = '0; ev_beats = 32'd0; ev_ready = 1'b0;
    if (p_ev != 0) begin
      wait (rst_n === 1'b1);
      forever begin
        @(posedge clk);
        ev_req   <= 1'b1;
        ev_addr  <= 64'h0000_0000_0100_0000 + 64'(ev_rd_cnt * 64);
        ev_beats <= 32'd8;
        ev_ready <= (($urandom_range(0,99)) > 5);   // 5% ??
        @(posedge clk);
        while (!ev_ack) @(posedge clk);
        ev_req <= 1'b0;
        // ?????? 8 ?
        for (int i = 0; i < 8; i++) begin
          @(posedge clk);
          while (!ev_valid) @(posedge clk);
        end
        ev_rd_cnt++;
        repeat (($urandom_range(0,20))) @(posedge clk);
      end
    end
  end

  // ==========================================================================
  //  ?173 OUT ?????? 16 ??
  // ==========================================================================
  int unsigned out_wr_cnt = 0;
  initial begin
    out_req = 1'b0; out_addr = '0; out_data = '0; out_strb = '1; out_beats = 16'd0;
    if (p_out != 0) begin
      wait (rst_n === 1'b1);
      repeat (200) @(posedge clk);
      forever begin
        out_req   <= 1'b1;
        out_addr  <= 64'h0000_0000_0700_0000 + 64'(out_wr_cnt * 512);
        out_data  <= {DATA_W{1'b0}} | 32'h1234_0000 | {DATA_W-32{1'b0}};
        out_strb  <= {DATA_W/8{1'b1}};
        out_beats <= 16;
        @(posedge clk);
        while (!out_gnt) @(posedge clk);
        out_req <= 1'b0;
        while (!out_done) @(posedge clk);
        out_wr_cnt++;
        repeat (($urandom_range(50,400))) @(posedge clk);
      end
    end
  end
"""
s=s.replace("endmodule", add + "\nendmodule")
# plusarg ??
s=s.replace('void\'($value$plusargs("SEED=%d",  p_seed));',
            'void\'($value$plusargs("SEED=%d",  p_seed));\n    void\'($value$plusargs("EV=%d",    p_ev));\n    void\'($value$plusargs("OUT=%d",   p_out));')
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("appended; EV arg=", "EV=%d" in s)
