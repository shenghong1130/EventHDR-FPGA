import io
p="rtl/tb/tb_ui_conc.sv"
s=io.open(p,encoding="utf-8").read()
old_sys="""  logic sys_clk = 1'b0;
  always #1.6667 sys_clk = ~sys_clk; // ~300 MHz?MIG ???"""
new_sys="""  logic sys_clk = 1'b0;
  // ??175?+PHASE=<ps> ? sys_clk ?? clk ????????????????
  int unsigned p_phase = 0;
  initial begin
    void'($value$plusargs("PHASE=%d", p_phase));
    if (p_phase != 0) #(p_phase / 1000.0);
    forever #1.6667 sys_clk = ~sys_clk;
  end"""
if old_sys in s:
    s=s.replace(old_sys,new_sys)
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("phase gen added:", "PHASE=%d" in s)
