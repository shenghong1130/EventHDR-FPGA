import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
# ? REQ/ACK ?? + ? ??? IFQ ?????
s=s.replace("  int unsigned scan_beats = 0;",
"""  int unsigned scan_beats = 0;
  // ?182???/???????"?????" vs "??????"?
  int unsigned sc_req_cnt = 0, sc_ack_cnt = 0;
  logic        scan_req_d = 1'b0;
  always @(posedge clk) begin
    scan_req_d <= scan_rd_req;
    if (scan_rd_req & ~scan_req_d) sc_req_cnt <= sc_req_cnt + 1;
    if (scan_rd_ack)               sc_ack_cnt <= sc_ack_cnt + 1;
  end

  // ?182????"????"?? OUT ???? IFQ???"????"
  int unsigned p_jam = 1;
  logic        burst_req = 1'b0;
  logic        out_req_eff;
  assign out_req_eff = out_req | burst_req;
  initial begin
    void\'($value$plusargs("JAM=%d", p_jam));
    if (p_jam != 0) begin
      wait (rst_n === 1'b1);
      wait (scan_beats >= (p_beats - 32));
      burst_req <= 1'b1;
      repeat (400) @(posedge clk);
      burst_req <= 1'b0;
    end
  end""")
s=s.replace("    .out_wr_req(out_req),", "    .out_wr_req(out_req_eff),")
s=s.replace('    $display("[ui] ?mux ???SCAN_BEATS=%0d (?? %0d) %s", scan_beats, p_beats, (scan_beats == p_beats) ? "OK" : "???");',
'''    $display("[ui] ?mux ???SCAN_BEATS=%0d (?? %0d) %s", scan_beats, p_beats, (scan_beats == p_beats) ? "OK" : "??");
    $display("[ui] ??????REQ=%0d ACK=%0d %s", sc_req_cnt, sc_ack_cnt,
             (sc_req_cnt == sc_ack_cnt) ? "(???)" : "(????????)");''')
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("ok:", "sc_ack_cnt" in s and "burst_req" in s)
