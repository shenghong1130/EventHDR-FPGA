# ============================================================================
#  export_xsa_t9.tcl —— 从 vivado_proj_t9 导出固定硬件平台（含 bit）
#  用途：交给软件人员，在 Vitis 里 create platform component → 选这个 .xsa
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
set out_dir [file join $script_dir xsa]
file mkdir $out_dir
set xsa [file join $out_dir efhi_axu15eg_t9.xsa]

open_project [file join $script_dir vivado_proj_t9 efhi_axu15eg.xpr]

set ps [get_property PROGRESS [get_runs impl_1]]
puts "=== impl_1 progress=$ps ==="
if {$ps ne "100%"} { error "impl_1 未完成，无法导出（$ps）" }

open_run impl_1
puts "=== 导出 XSA（-fixed -include_bit）==="
write_hw_platform -fixed -include_bit -force $xsa
puts "=== XSA: $xsa ==="
if {[file exists $xsa]} {
    puts "=== size = [file size $xsa] bytes ==="
} else {
    error "XSA 未生成"
}
close_project
puts "=== DONE ==="
