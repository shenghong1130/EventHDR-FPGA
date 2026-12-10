# ============================================================================
#  build_t31v20.tcl —— Vivado 2020.1 重建 t31（BD 由 2022.2 导出并用 2020.1 的 PS v3.3 还原）
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
set proj_dir [file join $script_dir vivado_proj_t31v20]
set bd_tcl   [file join $script_dir bd_system_usb0.tcl]

proc wait_run {run_name timeout_s} {
    set t 0
    while {$t < $timeout_s} {
        set ps [get_property PROGRESS [get_runs $run_name]]
        set st [get_property STATUS   [get_runs $run_name]]
        puts "  \[$run_name\] progress=$ps status=$st"
        if {$ps eq "100%"} { return 1 }
        if {[string match -nocase "*error*" $st] || [string match -nocase "*fail*" $st]} { return 0 }
        after 15000
        incr t 15
    }
    return 0
}

puts "=== create_project（2020.1）==="
create_project t31v20 $proj_dir -part xczu15eg-ffvb1156-2-e -force
set_property ip_repo_paths [list [file join $script_dir ip_repo]] [current_project]

puts "=== source BD tcl ==="
source $bd_tcl

set bd [get_files -quiet -filter {NAME =~ *system.bd}]
puts "  BD = $bd"
if {[llength $bd] == 0} { error "BD 未生成" }

generate_target all $bd

puts "=== make_wrapper ==="
set wrap [make_wrapper -files $bd -top]
puts "  wrapper = $wrap"
if {![file exists $wrap]} { error "wrapper 未生成: $wrap" }
add_files -norecurse $wrap
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1

puts "=== launch synth ==="
launch_runs synth_1 -jobs 8
if {![wait_run synth_1 3600]} { error "synth failed" }

open_run synth_1
set n_sd [llength [get_pins -hier -quiet *scan_done*]]
set n_ef [llength [get_cells -hier -quiet -filter {NAME =~ *efhi*}]]
puts "=== synth gate: pins_scan_done=$n_sd efhi_cells=$n_ef ==="
close_design
if {$n_sd == 0} { error "gate failed" }

puts "=== launch impl ==="
launch_runs impl_1 -to_step write_bitstream -jobs 8
if {![wait_run impl_1 5400]} { error "impl failed" }

open_run impl_1
report_utilization    -file [file join $script_dir rpt_util_t31v20.rpt]
report_timing_summary -file [file join $script_dir rpt_timing_t31v20.rpt]

set xsa [file join $script_dir xsa efhi_axu15eg_t31v20.xsa]
write_hw_platform -fixed -include_bit -force $xsa
puts "=== XSA = $xsa  size=[file size $xsa] ==="
puts "=== ALL DONE ==="
