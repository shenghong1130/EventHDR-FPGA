import io
s=io.open("fpga/jtag/board_B_case.tcl",encoding="utf-8").read()
s=s.replace("efhi_axu15eg_dbg_20261102_d.bit","efhi_axu15eg.bit")
io.open("fpga/jtag/board_B_oldbit.tcl","w",encoding="utf-8",newline="\n").write(s)
print("old-bit tcl written")
