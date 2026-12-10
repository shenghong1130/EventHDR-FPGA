# ============================================================================
#  build_fan_v20.tcl —— t31v20（2020.1 + USB0）加 J10 风扇引脚后重建
#    闸门：顶层端口 fan 存在；scan_done（pin 或 net）存在；hot_en 存在
#    产出：bit + XSA（efhi_axu15eg_t31v20.xsa 覆盖）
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

puts "=== 约束/顶层检查 ==="
puts "  xdc = [llength [get_files -quiet -filter {NAME =~ *fan_pin.xdc}]]"
puts "  top = [get_property top [current_fileset]]"

puts "=== reset + launch synth_1 ==="
reset_run synth_1
launch_runs synth_1 -jobs 8
if {![wait_run synth_1 3600]} { error "synth failed" }

open_run synth_1
set p_fan [llength [get_ports -quiet fan]]
set pin_sd [llength [get_pins -quiet -hierarchical *scan_done*]]
set net_sd [llength [get_nets -quiet -hierarchical *scan_done*]]
set pin_he [llength [get_pins -quiet -hierarchical *hot_en*]]
puts "=== gate: port_fan=$p_fan pin_sd=$pin_sd net_sd=$net_sd pin_hot_en=$pin_he ==="
close_design
if {$p_fan == 0} { error "gate failed: fan 端口不在网表" }
if {(($pin_sd + $net_sd) == 0) || ($pin_he == 0)} { error "gate failed: IP 逻辑不在网表" }

puts "=== launch impl_1 ==="
launch_runs impl_1 -to_step write_bitstream -jobs 8
if {![wait_run impl_1 5400]} { error "impl failed" }

open_run impl_1
report_utilization    -file [file join $script_dir rpt_util_t31v20_fan.rpt]
report_timing_summary -file [file join $script_dir rpt_timing_t31v20_fan.rpt]

set xsa [file join $script_dir xsa efhi_axu15eg_t31v20.xsa]
write_hw_platform -fixed -include_bit -force $xsa
puts "=== XSA = $xsa size=[file size $xsa] ==="
puts "=== ALL DONE ==="
