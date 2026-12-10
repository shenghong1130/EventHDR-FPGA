import io
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read().replace("_g.bit","_h.bit")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("tcl->_h:", "_h.bit" in s)
