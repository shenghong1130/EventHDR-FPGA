import io,re
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read()
s=re.sub(r"efhi_axu15eg_dbg_20261102_\w\.bit","efhi_axu15eg_fix187.bit",s)
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("bit path:", "efhi_axu15eg_fix187.bit" in s)
