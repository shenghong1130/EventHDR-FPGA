# ============================================================================
#  export_xsa_t30.tcl —— 从已验证工程 vivado_proj_t22 导出固定硬件平台（t30 bit）
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
set out_dir [file join $script_dir xsa]
file mkdir $out_dir
set xsa [file join $out_dir efhi_axu15eg_t30.xsa]

open_project [file join $script_dir vivado_proj_t22 efhi_axu15eg.xpr]

set ps [get_property PROGRESS [get_runs impl_1]]
puts "=== impl_1 progress=$ps ==="
if {$ps ne "100%"} { error "impl_1 未完成（$ps）" }

open_run impl_1
puts "=== 导出 XSA（-fixed -include_bit）==="
write_hw_platform -fixed -include_bit -force $xsa
puts "=== size = [file size $xsa] bytes ==="
close_project
puts "=== DONE ==="
