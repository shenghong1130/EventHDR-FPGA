# ============================================================================
#  run_xsim_board.tcl -- 用 XSim 跑上板架构（全官方 IP 模型）
#
#  为什么用 XSim 而不是 ModelSim：
#    * XSim 是 Vivado 原生，直接展开官方 IP 模型（含 MIG BFM、SmartConnect、PS VIP）
#    * 不需要 compile_simlib 的 453 个库
#    * 不需要 SystemC/XTLM
#    * DUT 就是上板的 efhi_axu15eg_top（BD + MIG 全在内）
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"

open_project $XPR

puts "=== switch to XSim ==="
set_property target_simulator XSim [current_project]

puts "=== add TB to sim_1 ==="
set tb "$ROOT/rtl/tb/tb_xsim_board.sv"
if {[llength [get_files -quiet -of_objects [get_filesets sim_1] $tb]] == 0} {
    add_files -fileset sim_1 -norecurse $tb
}
set_property include_dirs [list "$ROOT/rtl/rtl"] [get_filesets sim_1]
set_property top tb_xsim_board [get_filesets sim_1]
set_property top_lib xil_defaultlib [get_filesets sim_1]

# 让 sim_1 也编译上板顶层（efhi_axu15eg_top 与 BD）
update_compile_order -fileset sim_1

puts "=== drop memory-init .txt from sim compile list ==="
# MIG 的 *_mem_x16.txt / temp_mem.txt 是 $readmemh 的数据文件，
# 但 Vivado 把它们当成 Verilog 源塞进 xvlog，导致
#   ERROR: [VRFC 10-4982] syntax error near '000000000000'
set txts [get_files -quiet -all *.txt]
puts "  found [llength $txts] .txt files"
foreach f $txts {
    puts "  removing: [file tail $f]"
    catch {remove_files -fileset sim_1 $f}
}
# 再从 IP 的仿真文件列表里摘掉
foreach ip [get_ips -quiet ddr4_0] {
    foreach f [get_files -quiet -of_objects $ip] {
        if {[string match "*.txt" $f]} {
            puts "  ip-remove: [file tail $f]"
            catch {remove_files -of_objects $ip $f}
        }
    }
}

puts "=== sim_1 top = [get_property top [get_filesets sim_1]] ==="

puts "=== launch_simulation ==="
if {[catch {launch_simulation -mode behavioral} e]} {
    puts "LAUNCH-FAIL: $e"
    close_project
    exit 1
}
puts "LAUNCH-OK"

puts "=== run 20ms ==="
run 20 ms

puts "=== SIM DONE ==="
close_sim -quiet
close_project
exit 0
