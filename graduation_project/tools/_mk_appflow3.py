import io,re
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read()
lines=[l for l in s.split("\n") if "g < 0} { break }" not in l and "set g 0" not in l]
io.open(p,"w",encoding="utf-8",newline="\n").write("\n".join(lines))
print("removed dummy wait lines")
