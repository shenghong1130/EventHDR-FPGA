import io
p = "fpga/jtag/board_test_dbg.tcl"
s = io.open(p, encoding="utf-8").read()
s = s.replace('''puts "\\[jt] START ..."
mwr -force 0xA0000008 1''', '''puts "\\[jt] START ... (? 1 ???? 0?START ???????????????)"
mwr -force 0xA0000008 1
after 2
mwr -force 0xA0000008 0''')
s = s.replace('''    set st [mrd -force 0xA0000038]
    set stv [expr {$st & 0xFFFFFFFF}]''', '''    set ss [mrd -force 0xA0000038]
    if {![regexp {([0-9A-Fa-f]{8})\\s*$} [string trim $ss] -> hx]} { continue }
    set stv [expr "0x$hx"]''')
s = s.replace('''proc rd {name addr} {
    set v [mrd -force $addr]''', '''proc rdv {addr} {
    set ss [mrd -force $addr]
    if {[regexp {([0-9A-Fa-f]{8})\\s*$} [string trim $ss] -> hx]} { return [expr "0x$hx"] }
    return -1
}
proc rd {name addr} {
    set v [rdv $addr]''')
s = s.replace('''    puts [format "\\[res\\] %-16s 0x%08X  (%d)" $name [expr {$v & 0xFFFFFFFF}] [expr {$v & 0xFFFFFFFF}]]''', '''    puts [format "\\[res\\] %-16s 0x%08X  (%d)" $name [expr {$v & 0xFFFFFFFF}] $v]''')
io.open(p, "w", encoding="utf-8", newline="\n").write(s)
print("patched")
