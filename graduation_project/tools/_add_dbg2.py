import io
p="rtl/rtl/efhi_preprocess_top.sv"
s=io.open(p,encoding="utf-8").read()

# 1) ????????? ?170 ??????? ctrl_regs ?????
s=s.replace("""  // ??170?UI ????????????????? ctrl_regs ?????""",
"""  // ??172?UI ???"??/??"?? + ????????????
  //   0x130 POP_CNT      = ui_rd_valid & ui_rd_ready      ???????? = mux ???
  //   0x134 VOID_CNT     = pop & !scan_rd_valid           ???????? scan ? ????
  //   0x138 SCAN_BEATS   = scan_rd_valid & scan_rd_ready  ?scan ?????
  //   0x13C DRAIN_SNAP   = {tstate,quant_busy,scan_busy,outstanding,eng_idle}
  logic [31:0] ui_pop_cnt, ui_void_cnt, scan_beat_cnt, drain_snap, drain_stall_cnt;
  // ??170?UI ????????????????? ctrl_regs ?????""")

# 2) ?????
s=s.replace("""  .dbg_ui_asked(ui_asked_beats), .dbg_ui_seen(ui_seen_beats),""",
"""  .dbg_ui_asked(ui_asked_beats), .dbg_ui_seen(ui_seen_beats),
  .dbg_pop_cnt(ui_pop_cnt), .dbg_void_cnt(ui_void_cnt),
  .dbg_scan_beats(scan_beat_cnt), .dbg_drain_snap(drain_snap),""")

# 3) ??/??????? ?171 always_ff ???
s=s.replace("""      if (!ui_stall_latch && ui_stall_cnt == 16'hFFFF) begin""",
"""      // ??172 ??/????
      if (ui_rd_valid; ui_rd_ready) begin
        ui_pop_cnt <= ui_pop_cnt + 32'd1;
        if (!scan_rd_valid) ui_void_cnt <= ui_void_cnt + 32'd1;   // ?????? ? ??
      end
      if (scan_rd_valid; scan_rd_ready) scan_beat_cnt <= scan_beat_cnt + 32'd1;

      // ???????? DONE ? busy ?? 4096 ??? => ????
      if (tstate != T_DONE && mux_outstanding_ui != 0) begin
        if (drain_stall_cnt != 32'hFFFF_FFFF) drain_stall_cnt <= drain_stall_cnt + 32'd1;
      end else drain_stall_cnt <= 32'd0;
      if (drain_stall_cnt == 32'd8192) begin
        drain_snap <= {5'b0, tstate[2:0], quant_busy, scan_busy,
                       mux_outstanding_ui[7:0], eng_all_idle};
      end

      if (!ui_stall_latch; ui_stall_cnt == 16'hFFFF) begin""")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("top patched")
