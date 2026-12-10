# ============================================================================
#  fix_fan_polarity.tcl —— J10 风扇是**低有效**（厂家 BD 里 xlconstant_0 CONST_VAL=0）
#    把我们的 fan_const 从 1 改成 0
#
#  ★2026-10-29 更正：原脚本打开的是 `vivado_proj_t31v20/t31v20.xpr`（Vivado 2020.1
#    的旧工程）。当前的交付基线是 `vivado_proj_t22/efhi_axu15eg.xpr`（Vivado 2022.2，
#    WP5 迁移后、含 MIG native UI + 3 组 SI），风扇极性要在**这个**工程里改。
#    已核对：本工程 BD 里确有 `fan_const`（`system_fan_const_0`，CONST_VAL=1，待改 0），
#    且顶层有 `output wire [0:0] fan` 端口。
# ============================================================================
set script_dir [file normalize [file dirname [info script]]]
open_project [file join $script_dir vivado_proj_t22 efhi_axu15eg.xpr]
open_bd_design [get_files -quiet -filter {NAME =~ *system.bd}]

set c [get_bd_cells -quiet fan_const]
if {[llength $c] == 0} { error "找不到 fan_const" }
puts "=== 修改前 ==="
puts "  CONST_VAL = [get_property CONFIG.CONST_VAL $c]"
set_property -dict [list CONFIG.CONST_WIDTH {1} CONFIG.CONST_VAL {0}] $c
puts "=== 修改后 ==="
puts "  CONST_VAL = [get_property CONFIG.CONST_VAL $c]"

if {[catch {validate_bd_design} e]} { puts "VALIDATE-FAIL $e" } else { puts "VALIDATE-OK" }
save_bd_design
if {[catch {close_bd_design [current_bd_design]} e]} { puts "CLOSE-SKIP" }
close_project
puts "=== DONE ==="
