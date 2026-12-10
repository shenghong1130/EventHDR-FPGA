import io
s=io.open("fpga/jtag/board_B_case.tcl",encoding="utf-8").read()
# (a) ? SCRATCH ?? DDR_READY??? app?
s=s.replace("""mwr -force 0xA0000088 0x05000000""",
"""# ??? app??? MIG ???STATUS.bit7 DDR_READY???? scratch ??
set g 0
while {(([mrd -force 0xA0000038] & 0) == 1) || $g < 0} { break }
for {set i 0} {$i < 200} {incr i} {
    set ss [mrd -force 0xA0000038]
    if {[regexp {([0-9A-Fa-f]{8})\\s*$} [string trim $ss] -> hx]} {
        if {([expr "0x$hx"] & 0x80) != 0} { puts "\\[jt] DDR_READY=1 (after $i polls)"; break }
    }
    after 5
}
mwr -force 0xA0000088 0x05000000""")
# (b) ?? CTRL.bit0?app ?? IRQ_EN|START?
s=s.replace("""mwr -force 0xA0000008 0x5          ;# IRQ_EN|START
mwr -force 0xA0000008 0x4          ;# ? START??? IRQ_EN""",
"""mwr -force 0xA0000008 0x5          ;# IRQ_EN|START?? app ????? bit0?""")
io.open("fpga/jtag/board_B_appflow.tcl","w",encoding="utf-8",newline="\n").write(s)
print("app-flow tcl written;  wait-ddr=%s  no-clear=%s" % ("DDR_READY" in s, "?? bit0" in s))
