# ============================================================================
#  export_mig_only.tcl -- 只导出 ddr4_0 这一个 IP 的 ModelSim 仿真环境
#
#  为什么不用整个 BD 导出：整个 BD 会拉进 SmartConnect 的 XTLM(SystemC)，
#  生成 .cxx/.mem 而没有 vlog.prj。
#
#  只对 ddr4_0 导出时，Vivado 会按 Simulation_Mode=BFM 生成正确的
#  BFM 编译清单（vlog.prj / vcom.prj / simulate.do），其中 PHY 用 BFM 模型，
#  init_calib_complete 在仿真开始后固定延时即拉高，不依赖 DDR4 颗粒。
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set OUT  "$ROOT/msim/mig_bfm"

file mkdir $OUT

open_project $XPR

set_property target_simulator ModelSim [current_project]
if {[file exists "D:/simlib/modelsim/modelsim.ini"]} {
    set_property compxlib.modelsim_compiled_library_dir {D:/simlib/modelsim} [current_project]
}

set ip [get_ips ddr4_0]
puts "=== Simulation_Mode = [get_property -quiet CONFIG.Simulation_Mode $ip] ==="

puts "=== export_simulation for ddr4_0 only ==="
if {[catch {
    export_simulation -simulator modelsim -of_objects $ip -directory $OUT -force
} e]} {
    puts "EXPORT-FAIL: $e"
    close_project
    exit 1
}
puts "EXPORT-OK"

puts "=== generated files ==="
foreach f [glob -nocomplain -directory $OUT *] {
    if {[file isdirectory $f]} {
        puts "  [file tail $f]/ : [llength [glob -nocomplain -directory $f *]] entries"
        foreach g [glob -nocomplain -directory $f *] {
            puts "     [file tail $g]  [expr {[file isdirectory $g] ? \"\[dir\]\" : \"[file size $g] B\"}]"
        }
    } else {
        puts "  [file tail $f]  [file size $f] B"
    }
}

close_project
exit 0
