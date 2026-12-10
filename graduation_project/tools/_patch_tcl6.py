import io
p="fpga/jtag/board_B_appflow.tcl"
s=io.open(p,encoding="utf-8").read()
if "0xA0000130" not in s:
    s=s.replace("rd SELFTEST_12C    0xA000012C",
                "rd SELFTEST_12C    0xA000012C\nrd POP_CNT         0xA0000130\nrd VOID_CNT        0xA0000134\nrd SCAN_BEATS      0xA0000138")
    io.open(p,"w",encoding="utf-8",newline="\n").write(s)
print("tcl has 0x130..0x138:", all(x in s for x in ["0xA0000130","0xA0000134","0xA0000138"]))
