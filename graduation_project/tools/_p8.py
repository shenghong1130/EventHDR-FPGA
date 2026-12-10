import io
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read().replace("_e.bit","_f.bit")
if "0xA000013C" not in s:
    s=s.replace("rd VOID_CNT        0xA0000134",
                "rd VOID_CNT        0xA0000134\nrd DRAIN_SNAP      0xA0000138\nrd LAST_BEATS      0xA000013C\nrd LAST_ADDR       0xA0000140")
io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("tcl:", "_f.bit" in s, "0xA000013C" in s)
