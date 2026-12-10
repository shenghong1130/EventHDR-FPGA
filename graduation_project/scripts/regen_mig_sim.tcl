# ============================================================================
#  regen_mig_sim.tcl -- 按 Simulation_Mode=BFM 重新生成 ddr4_0 的仿真模型
#
#  现状：ddr4_0_sim_netlist.v 里 init_calib_complete 由 calDone_gated 驱动
#        ⇒ 这是 PIN(门级) 路径，必须真实 DDR4 颗粒参与校准。
#        而 xci 里 Simulation_Mode = BFM。
#  ⇒ simulation target 是旧版生成的，没有按 BFM 重建。
#
#  本脚本 reset + generate simulation target，使其产出 BFM 行为模型
#  （BFM 下 init_calib_complete 在仿真开始后固定延时即拉高，不依赖颗粒）。
# ============================================================================

set ROOT "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai"
set XPR  "$ROOT/fpga/vivado_proj_t22/efhi_axu15eg.xpr"

open_project $XPR
set ip [get_ips ddr4_0]

puts "=== Simulation_Mode ==="
puts "  [get_property -quiet CONFIG.Simulation_Mode $ip]"

puts "=== current targets ==="
foreach t [get_property -quiet TARGETS $ip] { puts "  $t" }

puts "=== reset_target simulation ==="
if {[catch {reset_target simulation $ip} e]} { puts "  reset warn: $e" } else { puts "  OK" }

puts "=== generate_target simulation ==="
if {[catch {generate_target simulation $ip} e]} {
    puts "GEN-FAIL: $e"
    close_project
    exit 1
}
puts "GEN-OK"

close_project
exit 0
