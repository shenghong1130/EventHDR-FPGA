import io,re
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read()
# ???? START?????app ???
lines=s.split("\n")
out=[l for l in lines if not re.search(r"mwr -force 0xA0000008\s+0x4\b", l)]
s="\n".join(out)
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("removed CTRL=0x4:", len(lines)-len(out))
