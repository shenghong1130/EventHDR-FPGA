import io
p = "fpga/jtag/board_B_case.tcl"
s = io.open(p, encoding="utf-8").read()
s = s.replace('''rd DBG_EVT_FLAGS   0xA0000230''', '''rd DBG_EVT_FLAGS   0xA0000230
puts "=== \\u00a7170 UI \\u8bfb\\u901a\\u9053\\u8bca\\u65ad ==="
rd UI_RD_ASKED     0xA0000240
rd UI_RD_SEEN      0xA0000250
rd UI_RD_SNAP      0xA0000260''')
io.open(p, "w", encoding="utf-8", newline="\n").write(s)
print("patched board_B_case.tcl")
