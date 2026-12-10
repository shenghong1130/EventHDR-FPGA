import io
p="rtl/tb/tb_ui_path.sv"
s=io.open(p,encoding="utf-8").read()

# 1) ?? raw ?? + ????
s=s.replace("""  logic        ui_rd_req, ui_rd_ack, ui_rd_valid, ui_rd_last, ui_rd_ready;""",
"""  logic        ui_rd_req, ui_rd_ack, ui_rd_valid, ui_rd_last, ui_rd_ready;
  // ?170 ?????bridge ???? ? ?? ? mux??? ready?????
  logic        br_rd_valid, br_rd_last, br_rd_ready;
  logic [DATA_W-1:0] br_rd_data;
  logic        stall;""")

# 2) bridge ??? raw
s=s.replace("""    .rd_valid(ui_rd_valid), .rd_data(ui_rd_data), .rd_last(ui_rd_last), .rd_ready(ui_rd_ready),""",
"""    .rd_valid(br_rd_valid), .rd_data(br_rd_data), .rd_last(br_rd_last), .rd_ready(br_rd_ready),""")

# 3) ?????????????
s=s.replace("""  // ------------------------------------------------ ?? / ??""",
"""  // ------------------------------------------------ ??????170?
  int unsigned beat_idx = 0;
  always @(posedge clk) begin
    if (!rst_n) begin
      stall    <= 1'b0;
      beat_idx <= 0;
    end else begin
      if (br_rd_valid; br_rd_ready) beat_idx <= beat_idx + 1;
      if (p_stall > 0)            stall <= (($urandom_range(0,99)) < p_stall);
      else if (p_gap > 0)         stall <= ((beat_idx % p_gap) == (p_gap - 1));
      else                        stall <= 1'b0;
    end
  end

  assign ui_rd_valid  = br_rd_valid;
  assign ui_rd_data   = br_rd_data;
  assign ui_rd_last   = br_rd_last;
  assign br_rd_ready  = ui_rd_ready && !stall;   // ??? ready??????????

  // ------------------------------------------------ ?? / ??""")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("gate patched")
