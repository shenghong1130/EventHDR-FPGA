import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
if "cmd_req_cnt" not in s:
    s=s.replace("  int unsigned sc_req_cnt = 0, sc_ack_cnt = 0;",
"""  int unsigned sc_req_cnt = 0, sc_ack_cnt = 0;
  // ?185?UI ?????mux?bridge???????????
  int unsigned cmd_req_cnt = 0, cmd_ack_cnt = 0;
  logic ui_req_d = 1'b0;
  always @(posedge clk) begin
    ui_req_d <= ui_rd_req;
    if (ui_rd_req & ~ui_req_d)   cmd_req_cnt <= cmd_req_cnt + 1;
    if (ui_rd_req & ui_rd_ack)   cmd_ack_cnt <= cmd_ack_cnt + 1;
  end""")
    s=s.replace('''    $display("[ui] ??????REQ=%0d ACK=%0d %s", sc_req_cnt, sc_ack_cnt,
             (sc_req_cnt == sc_ack_cnt) ? "(???)" : "(????????)");''',
'''    $display("[ui] ?UI???CMD_REQ=%0d CMD_ACK=%0d  (?? scan 9375 ?)", cmd_req_cnt, cmd_ack_cnt);''')
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("ok:", "cmd_req_cnt" in s)
