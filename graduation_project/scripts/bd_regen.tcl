# 恢复 BD 后重新生成（确认 system_wrapper.v 与 BD 一致）
set proj_file "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set bd_file   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/bd/system/system.bd"

open_project $proj_file
open_bd_design $bd_file

puts "=== 当前接口 net（应含 axi_smc_data_M00_AXI）==="
foreach n [get_bd_intf_nets -quiet] { puts "  net $n" }

if {[catch {generate_target all [get_files $bd_file]} err]} {
    puts "=== generate 失败：$err ==="
} else {
    puts "=== generate 成功 ==="
}

save_bd_design
puts "=== REGEN_DONE ==="
exit 0
