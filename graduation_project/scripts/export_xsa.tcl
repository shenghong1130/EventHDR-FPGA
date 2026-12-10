# ============================================================================
#  export_xsa.tcl —— 导出 XSA（含 bitstream），给 Vitis 做 platform / FSBL / 应用
#     vivado -mode batch -source fpga/export_xsa.tcl
#  产物：fpga/efhi_axu15eg.xsa
#  说明：
#    · -fixed 表示硬件已固定（BD 地址映射、PS 配置都写死在 XSA 里）
#    · -include_bit 把 system_wrapper.bit 打进 XSA，FSBL 会随 BOOT.BIN 一起加载 PL
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
open_project [file join $script_dir vivado_proj efhi_axu15eg.xpr]
puts "=== impl status: [get_property STATUS [get_runs impl_1]] ==="
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} {
    error "先跑 fpga/run_impl.tcl（impl_1 未完成）"
}
open_run impl_1
set xsa [file join $script_dir efhi_axu15eg.xsa]
write_hw_platform -fixed -include_bit -force $xsa
puts "=== XSA: $xsa ([file size $xsa] bytes) ==="
