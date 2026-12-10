import io
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read().replace("_d.bit","_e.bit")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("tcl-> _e.bit:", "_e.bit" in s)
