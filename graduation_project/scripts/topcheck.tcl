# ============================================================================
#  topcheck.tcl —— 只验证「能否把 top 设成 efhi_axu15eg_top」（1 分钟，不综合）
#
#  背景（第 5 次 rebuild 的 CRITICAL WARNING）：
#    [filemgmt 20-742] The top module "efhi_axu15eg_top" ... can not be validated.
#    The current project is using automatic hierarchy update mode, and hence a new
#    suitable replacement top will be automatically selected.
#    Resolution: set_property source_mgmt_mode None [current_project]
#
#  以及事实：efhi_axu15eg_top.v 只在 sim_smc fileset，不在 sources_1。
#  本脚本验证 ① source_mgmt_mode None ② add_files -fileset sources_1 ③ set top
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set TOPV "$ROOT/fpga/rtl/efhi_axu15eg_top.v"
set WRAPV "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.gen/sources_1/bd/system/hdl/system_wrapper.v"

open_project $XPR
puts "TOPCHECK: opened"

puts "TOPCHECK: source_mgmt_mode(before) = [get_property source_mgmt_mode [current_project]]"
if {[catch {set_property source_mgmt_mode None [current_project]} e]} {
    puts "TOPCHECK: source_mgmt_mode FAILED: $e"
} else {
    puts "TOPCHECK: source_mgmt_mode(after)  = [get_property source_mgmt_mode [current_project]]"
}

catch {add_files -fileset sources_1 -norecurse $WRAPV}
catch {add_files -fileset sources_1 -norecurse $TOPV}
puts "TOPCHECK: top file in sources_1 = [llength [get_files -quiet -of_objects [get_filesets sources_1] efhi_axu15eg_top.v]]"
puts "TOPCHECK: wrap file in sources_1 = [llength [get_files -quiet -of_objects [get_filesets sources_1] system_wrapper.v]]"

if {[catch {set_property top efhi_axu15eg_top [get_filesets sources_1]} e]} {
    puts "TOPCHECK: set top FAILED: $e"
}
catch {update_compile_order -fileset sources_1}

puts "TOPCHECK: TopModule = [get_property top [get_filesets sources_1]]"
puts "TOPCHECK: is_top_auto = [get_property -quiet top_auto_set [get_filesets sources_1]]"

close_project
puts "TOPCHECK: done"
exit 0
