import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
if "LOST" not in s:
    s=s.replace("  // ------------------------------------------------ ?? / ??",
"""  // ?186???"?????? scan"??????????????
  int unsigned n_lost = 0;
  always @(posedge clk) begin
    if (rst_n & ui_rd_valid & ui_rd_ready & !scan_rd_valid) begin
      n_lost <= n_lost + 1;
      $display("[LOST] t=%0t last=%b ifq_empty=%b hkind=%0d hbeats=%0d sc_act=%b scan_req=%b",
               $time, ui_rd_last, u_mux_ui.ifq_empty, u_mux_ui.ifq_hkind,
               u_mux_ui.ifq_hbeats, u_mux_ui.ui_sc_act, scan_rd_req);
    end
  end

  // ------------------------------------------------ ?? / ??""",1)
    s=s.replace('''    $display("[ui] ?UI???CMD_REQ=%0d CMD_ACK=%0d  (?? scan 9375 ?)", cmd_req_cnt, cmd_ack_cnt);''',
'''    $display("[ui] ?UI???CMD_REQ=%0d CMD_ACK=%0d", cmd_req_cnt, cmd_ack_cnt);
    $display("[ui] ??????LOST=%0d", n_lost);''')
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("monitor:", "LOST" in s)
