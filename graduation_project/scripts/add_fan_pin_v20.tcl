# ============================================================================
#  add_fan_pin_v20.tcl —— 在 t31v20（Vivado 2020.1，含 USB0）上加入风扇常高引脚 J10
#    1) BD: create_bd_port fan + xlconstant(1'b1)
#    2) 约束: fan_pin.xdc（PACKAGE_PIN J10 / LVCMOS33）
#    3) 重新生成 wrapper 并确认端口
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
set xdc_path   [file join $script_dir fan_pin.xdc]

open_project [file join $script_dir vivado_proj_t31v20 t31v20.xpr]
open_bd_design [get_files -quiet -filter {NAME =~ *system.bd}]

if {[llength [get_bd_ports -quiet fan]] == 0} {
    create_bd_port -dir O fan
    set cst [create_bd_cell -type ip -vlnv xilinx.com:ip:xlconstant:1.1 fan_const]
    set_property -dict [list CONFIG.CONST_WIDTH {1} CONFIG.CONST_VAL {1}] $cst
    connect_bd_net [get_bd_pins fan_const/dout] [get_bd_ports fan]
    puts "BD-PORT: fan 已创建（常量 1'b1）"
} else {
    puts "BD-PORT: fan 已存在"
}

if {[catch {validate_bd_design} e]} { puts "VALIDATE-FAIL $e" } else { puts "VALIDATE-OK" }
save_bd_design
if {[catch {close_bd_design [current_bd_design]} e]} { puts "CLOSE-SKIP" }

# ---------------- 约束 ----------------
if {[llength [get_files -quiet -filter {NAME =~ *fan_pin.xdc}]] == 0} {
    add_files -fileset constrs_1 -norecurse $xdc_path
    puts "XDC: fan_pin.xdc 已加入"
} else {
    puts "XDC: 已存在"
}

# ---------------- 重新生成 wrapper ----------------
set bd [get_files -quiet -filter {NAME =~ *system.bd}]
generate_target all $bd
set wr [lindex [glob -nocomplain [file join $script_dir vivado_proj_t31v20 t31v20.srcs sources_1 bd system hdl system_wrapper.v]] 0]
if {$wr ne "" && [file exists $wr]} { file delete -force $wr }
set made [make_wrapper -files $bd -top]
puts "WRAPPER: $made"
if {[llength [get_files -quiet -filter {NAME =~ *system_wrapper.v}]] == 0} { add_files -norecurse $made }
set_property top system_wrapper [current_fileset]
update_compile_order -fileset sources_1

puts "=== wrapper 端口 ==="
set fh [open $made r]; set txt [read $fh]; close $fh
foreach ln [split $txt "\n"] {
    if {[string match "*fan*" $ln]} { puts "  [string trim $ln]" }
}
puts "TOP: [get_property top [current_fileset]]"
close_project
puts "=== DONE ==="
