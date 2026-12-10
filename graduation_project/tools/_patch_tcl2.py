import io
p = "fpga/jtag/board_test_dbg.tcl"
s = io.open(p, encoding="utf-8").read()
s = s.replace('mwr -force 0xA000010C 65536        ;# CLEAR_LEN 64KB',
              'mwr -force 0xA000010C 0            ;# CLEAR_LEN = 0 => ?? 9.6 MB??????????????')
io.open(p, "w", encoding="utf-8", newline="\n").write(s)
print("patched CLEAR_LEN -> 0")
