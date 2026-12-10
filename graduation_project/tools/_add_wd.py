import io
# ? absmax_quant???????????????+ lost ??
p="rtl/rtl/absmax_quant.sv"
s=io.open(p,encoding="utf-8").read()
if "rq_stall_cnt" not in s:
    s=s.replace("logic [31:0]       iss_cnt;",
"""logic [31:0]       iss_cnt;
  // ??183????????? ?? ??????????????mux ???/???????
  //   ?????????? lost_flag??? rq_out ????????????
  logic [15:0]       rq_stall_cnt;
  logic              lost_flag;""")
    # ??
    s=s.replace("        rd_pending <= 1'b0;",
"""        rd_pending   <= 1'b0;
        rq_stall_cnt <= 16'd0;
        lost_flag    <= 1'b0;""",1)
    # S_QUANT ?????? + ????
    s=s.replace("""          // ????????? AR ???? ? rd_valid ????
          if (rd_valid) begin""",
"""          // ??183?????????? 65535 ????????????????
          if (rd_valid) begin
            rq_stall_cnt <= 16'd0;
          end else if (rq_out != 2'd0) begin
            if (rq_stall_cnt != 16'hFFFF) rq_stall_cnt <= rq_stall_cnt + 16'd1;
            else begin
              rq_stall_cnt <= 16'd0;
              rd_pending   <= 1'b0;
              lost_flag    <= 1'b1;
              if (rq_out != 2'd0) rq_out <= rq_out - 2'd1;   // ??????
            end
          end

          // ????????? AR ???? ? rd_valid ????
          if (rd_valid) begin""")
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("absmax:", "rq_stall_cnt" in s and "lost_flag" in s)

# ? top?scan_req/ack ??????????? mux?+ ?? lost_flag
q="rtl/rtl/efhi_preprocess_top.sv"
t=io.open(q,encoding="utf-8").read()
if "scan_req_cnt" not in t:
    t=t.replace("  logic [31:0] abs_total_beats, abs_iss_cnt, abs_flags;",
"""  logic [31:0] abs_total_beats, abs_iss_cnt, abs_flags;
  // ??183?scan ??/?????????"????? mux ??"?+ ?? lost ??
  logic [15:0] scan_req_cnt, scan_ack_cnt;
  logic [15:0] scan_req_d;
  logic [31:0] abs_lost;""")
    t=t.replace("  assign abs_flags       = {26'b0, u_absmax_quant.state[2:0], u_absmax_quant.rd_pending, u_absmax_quant.rq_out};",
"""  assign abs_flags       = {26'b0, u_absmax_quant.state[2:0], u_absmax_quant.rd_pending, u_absmax_quant.rq_out};
  assign abs_lost        = {16'b0, u_absmax_quant.rq_stall_cnt[15:0] | {15'b0, u_absmax_quant.lost_flag}};
  always_ff @(posedge clk or negedge dp_reset_n) begin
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
  end""")
    t=t.replace("  .dbg_last_beats(abs_total_beats), .dbg_last_addr(abs_iss_cnt), .dbg_abs_flags(abs_flags),",
                "  .dbg_last_beats(abs_total_beats), .dbg_last_addr(abs_iss_cnt), .dbg_abs_flags(abs_flags),\n  .dbg_reqack({scan_ack_cnt, scan_req_cnt}), .dbg_lost(abs_lost),")
    io.open(q,"w",encoding="utf-8",newline="\n").write(t)
print("top:", "scan_req_cnt" in t)

# ? ctrl_regs?0x148 REQACK / 0x14C LOST
r="rtl/rtl/ctrl_regs_axi_lite.sv"
c=io.open(r,encoding="utf-8").read()
if "dbg_reqack" not in c:
    c=c.replace("  input  logic [31:0] dbg_abs_flags,",
                "  input  logic [31:0] dbg_abs_flags,\n  input  logic [31:0] dbg_reqack,    // 0x148 {ack[15:0],req[15:0]}\n  input  logic [31:0] dbg_lost,")
    c=c.replace("        12'h144:                 s_axi_rdata <= dbg_abs_flags;",
                "        12'h144:                 s_axi_rdata <= dbg_abs_flags;\n        12'h148:                 s_axi_rdata <= dbg_reqack;\n        12'h14C:                 s_axi_rdata <= dbg_lost;")
    io.open(r,"w",encoding="utf-8",newline="\n").write(c)
print("ctrl:", "dbg_reqack" in c)
