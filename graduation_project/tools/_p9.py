import io
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read().replace("_f.bit","_g.bit")
if "0xA0000144" not in s:
    s=s.replace("rd LAST_ADDR       0xA0000140","rd LAST_ADDR       0xA0000140\nrd ABS_FLAGS       0xA0000144")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("tcl:", "_g.bit" in s, "0xA0000144" in s)
