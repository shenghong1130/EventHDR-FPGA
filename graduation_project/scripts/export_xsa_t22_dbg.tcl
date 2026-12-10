# ============================================================================
#  export_xsa_t22_dbg.tcl —— 从 vivado_proj_t22 导出与**本轮 bit 同源**的 XSA
#
#  用途：上板验证 §168/§169 的 bit（DM 单 burst 修复 + 调试寄存器 0x200~0x230）
#  产物：fpga/xsa/efhi_axu15eg_dbg_20261102.xsa（含 bitstream）
#
#  注意：psu_init 与 bit 必须同源（历史上混用 psu_init 导致 PHY 起不来）
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
set xpr  [file join $script_dir vivado_proj_t22 efhi_axu15eg.xpr]
set out  [file join $script_dir xsa efhi_axu15eg_dbg_20261102.xsa]

open_project $xpr
puts "=== impl status: [get_property STATUS [get_runs impl_1]] ==="
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "impl_1 未完成，先跑 fpga/rebuild_all.tcl"
}
file mkdir [file dirname $out]
open_run impl_1
write_hw_platform -fixed -include_bit -force $out
puts "=== XSA: $out ([file size $out] bytes) ==="
close_project
