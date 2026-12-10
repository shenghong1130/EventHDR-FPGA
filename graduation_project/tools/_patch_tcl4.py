import io
p="fpga/jtag/board_B_case.tcl"
s=io.open(p,encoding="utf-8").read().replace("_b.bit","_c.bit")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("bit ->", "_c.bit" in s)
