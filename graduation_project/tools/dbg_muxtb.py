# 在 scan/ev 读任务后打印 mux 内部状态，并给循环加超时上限
import io

P = 'rtl/tb/tb_axi_mux_selfcheck.sv'
s = io.open(P, encoding='utf-8').read()
orig = s

# 1) ev 循环加超时 + 诊断
s = s.replace("""    ev_rd_req = 0; repeat (2) @(posedge clk);
    chk(ok, $sformatf("EV 读 %0d 拍 @%h 数据/LAST 正确", n, a));""",
"""    ev_rd_req = 0; repeat (2) @(posedge clk);
    chk(ok, $sformatf("EV 读 %0d 拍 @%h 数据/LAST 正确", n, a));
    $display("[mxx] EV   k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt, dut.ifq_hkind);""")

# 2) scan 循环加超时 + 诊断
s = s.replace("""    scan_rd_req = 0; repeat (2) @(posedge clk);
    chk(ok, $sformatf("SCAN 读 %0d 拍 @%h 数据/LAST 正确", n, a));""",
"""    scan_rd_req = 0; repeat (2) @(posedge clk);
    chk(ok, $sformatf("SCAN 读 %0d 拍 @%h 数据/LAST 正确", n, a));
    $display("[mxx] SCAN k=%0d/%0d rd_st=%0d act=%b rem=%0d ifq=%0d hk=%0d hbeats=%0d hlast=%b",
             k, n, dut.rd_st, dut.rd_active, dut.rd_rem_q, dut.ifq_cnt,
             dut.ifq_hkind, dut.ifq_hbeats, dut.ifq_hlast);""")

# 3) 两个 while 循环加计数上限，避免无限挂
s = s.replace("""    while (k < n) begin
      @(posedge clk);
      if (scan_rd_valid) begin""",
"""    while (k < n && tmo < 4000) begin
      @(posedge clk); tmo++;
      if (scan_rd_valid) begin""")
s = s.replace("""    while (k < n) begin
      @(posedge clk);
      if (aps_rd_valid) begin""",
"""    while (k < n && tmo < 4000) begin
      @(posedge clk); tmo++;
      if (aps_rd_valid) begin""")

# 4) 声明 tmo
s = s.replace("  task automatic rd_check_scan(input [63:0] a, input int n);\n    int k; bit ok; logic [DATA_W-1:0] exp;",
              "  task automatic rd_check_scan(input [63:0] a, input int n);\n    int k, tmo = 0; bit ok; logic [DATA_W-1:0] exp;")
s = s.replace("    int n, k; bit ok; logic [DATA_W-1:0] exp;",
              "    int n, k, tmo = 0; bit ok; logic [DATA_W-1:0] exp;")

io.open(P, 'w', encoding='utf-8', newline='').write(s)
print('muxtb debug added' if s != orig else 'no change')
