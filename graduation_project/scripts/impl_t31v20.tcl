# ============================================================================
#  impl_t31v20.tcl —— 复用已完成的 synth_1，校验后跑 impl → bit → XSA（2020.1）
#  闸门修正：2020.1 下 scan_done 可能是 net 而非 pin，pin/net 任一存在即通过
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
open_project [file join $script_dir vivado_proj_t31v20 t31v20.xpr]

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

set sps [get_property PROGRESS [get_runs synth_1]]
puts "=== synth_1 progress=$sps ==="
if {$sps ne "100%"} { error "synth_1 未完成（$sps）" }

puts "=== 闸门（open_run 后统计）==="
open_run synth_1
set pin_sd [llength [get_pins -quiet -hierarchical *scan_done*]]
set net_sd [llength [get_nets -quiet -hierarchical *scan_done*]]
set pin_he [llength [get_pins -quiet -hierarchical *hot_en*]]
set pin_st [llength [get_pins -quiet -hierarchical *st_status*]]
puts "  gate: pin_scan_done=$pin_sd net_scan_done=$net_sd pin_hot_en=$pin_he pin_st_status=$pin_st"
close_design
if {($pin_sd + $net_sd) == 0} { error "gate failed: scan_done 不在网表" }
if {$pin_he == 0}            { error "gate failed: hot_en 不在网表" }

puts "=== launch impl ==="
launch_runs impl_1 -to_step write_bitstream -jobs 8
if {![wait_run impl_1 5400]} { error "impl failed" }

open_run impl_1
report_utilization    -file [file join $script_dir rpt_util_t31v20.rpt]
report_timing_summary -file [file join $script_dir rpt_timing_t31v20.rpt]
set xsa [file join $script_dir xsa efhi_axu15eg_t31v20.xsa]
write_hw_platform -fixed -include_bit -force $xsa
puts "=== XSA = $xsa size=[file size $xsa] ==="
puts "=== ALL DONE ==="
