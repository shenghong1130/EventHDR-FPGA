import io
q="rtl/rtl/efhi_preprocess_top.sv"
t=io.open(q,encoding="utf-8").read()
t=t.replace("  logic ui_ack_d;\n  always_ff @(posedge clk or negedge dp_reset_n) begin\n    if (!dp_reset_n) begin ui_cmd_cnt <= 16'd0; ui_ack_d <= 1'b0; end",
            "  always_ff @(posedge clk or negedge dp_reset_n) begin\n    if (!dp_reset_n) begin ui_cmd_cnt <= 16'd0; end")
t=t.replace("      ui_ack_d <= ui_rd_ack;\n      if (ui_rd_ack & ~ui_ack_d) begin\n        if (ui_cmd_cnt != 16'hFFFF) ui_cmd_cnt <= ui_cmd_cnt + 16'd1;\n      end\n    end\n  end",
            "      if (ui_rd_ack & ~ui_ack_d) begin\n        if (ui_cmd_cnt != 16'hFFFF) ui_cmd_cnt <= ui_cmd_cnt + 16'd1;\n      end\n    end\n  end")
io.open(q,"w",encoding="utf-8",newline="\n").write(t)
print("decl removed")
