# ============================================================================
#  run_impl.tcl —— 在已建好的工程上跑 实现（place & route）+ 出 bitstream
#     vivado -mode batch -source fpga/run_impl.tcl
#  用途：综合只保证 setup 收敛（hold 由布局布线修），本脚本给出**布线后**的
#        WNS/WHS 与最终 .bit，是"能否上板"的可信判据。
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
open_project [file join $script_dir vivado_proj efhi_axu15eg.xpr]
puts "=== impl: [get_property STATUS [get_runs synth_1]] ==="

launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
set prog [get_property PROGRESS [get_runs impl_1]]
puts "=== impl progress=$prog status=[get_property STATUS [get_runs impl_1]] ==="
if {$prog ne "100%"} { error "实现未完成：$prog" }

open_run impl_1
report_utilization            -file [file join $script_dir rpt_util_impl.rpt]
report_timing_summary -max_paths 10 -file [file join $script_dir rpt_timing_impl.rpt]
report_ram_utilization        -file [file join $script_dir rpt_ram_impl.rpt]
set bit [glob -nocomplain [file join $script_dir vivado_proj *.runs impl_1 *.bit]]
puts "=== BITSTREAM: $bit ==="
puts "=== IMPL OK ==="
