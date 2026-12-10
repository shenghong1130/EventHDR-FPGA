set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
open_project "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set xsa "$ROOT/fpga/xsa/efhi_axu15eg_t22.xsa"
file mkdir [file dirname $xsa]
if {[catch {write_hw_platform -fixed -include_bit -force $xsa} e]} {
    puts "XSA-FAIL: $e"
} else {
    puts "XSA-OK: $xsa  size=[file size $xsa]"
}
close_project
exit 0
