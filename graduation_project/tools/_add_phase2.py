import io,re
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
s=s.replace("always #1.6667 sys_clk = ~sys_clk;",
"""// ?175?+PHASE=<ps> ? sys_clk ?????????????????
  int unsigned p_phase = 0;
  initial begin
    void'($value$plusargs("PHASE=%d", p_phase));
    if (p_phase != 0) #(p_phase / 1000.0);
    forever #1.6667 sys_clk = ~sys_clk;
  end""")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("ok:", "PHASE=%d" in s)
