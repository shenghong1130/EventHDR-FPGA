import io
q="rtl/rtl/efhi_preprocess_top.sv"
t=io.open(q,encoding="utf-8").read()
# ? UI ?????ui_rd_ack?????? scan_req/ack ??
if "ui_cmd_cnt" not in t:
    t=t.replace("  logic [15:0] scan_req_cnt, scan_ack_cnt;",
                "  logic [15:0] ui_cmd_cnt;   // ?185?UI ?????ui_rd_ack ????")
    t=t.replace("""  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin scan_req_cnt <= 16'd0; scan_ack_cnt <= 16'd0; scan_req_d <= 16'd0; end
    else begin
      scan_req_d <= {15'b0, scan_rd_req};
      if (scan_rd_req & ~scan_req_d[0]) begin
        if (scan_req_cnt != 16'hFFFF) scan_req_cnt <= scan_req_cnt + 16'd1;
      end
      if (scan_rd_ack) begin
        if (scan_ack_cnt != 16'hFFFF) scan_ack_cnt <= scan_ack_cnt + 16'd1;
      end
    end
  end""",
"""  logic ui_ack_d;
  always_ff @(posedge clk or negedge dp_reset_n) begin
    if (!dp_reset_n) begin ui_cmd_cnt <= 16'd0; ui_ack_d <= 1'b0; end
    else begin
      ui_ack_d <= ui_rd_ack;
      if (ui_rd_ack & ~ui_ack_d) begin
        if (ui_cmd_cnt != 16'hFFFF) ui_cmd_cnt <= ui_cmd_cnt + 16'd1;
      end
    end
  end""")
    t=t.replace("  .dbg_reqack({scan_ack_cnt, scan_req_cnt}), .dbg_lost(abs_lost),",
                "  .dbg_reqack({16'd0, ui_cmd_cnt}), .dbg_lost(abs_lost),")
    io.open(q,"w",encoding="utf-8",newline="\n").write(t)
print("ok:", "ui_cmd_cnt" in t)
