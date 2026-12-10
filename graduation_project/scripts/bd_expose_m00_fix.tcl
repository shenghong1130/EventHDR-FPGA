# ============================================================================
#  bd_expose_m00_fix.tcl —— 修 bd_expose_m00.tcl 留下的地址段问题
#
#  上一版做了什么：
#    断开 net "axi_smc_data_M00_AXI"（原本连 axi_smc_data/M00_AXI ↔ zynq/S_AXI_HP0_FPD）
#    把两端各自引出为 BD 顶层端口
#      ⇒ M00_AXI_0        ✅ 成功
#      ⇒ S_AXI_HP0_FPD_0  ✅ 成功
#    但 generate_target 失败：
#      ERROR: [BD 41-1075] Cannot assign slave segment
#             '/zynq_ultra_ps_e_0/SAXIGP2/HP0_DDR_LOW'
#             into address space '/efhi_0/M_AXI'
#      ERROR: [BD 41-1031] Hdl Generation failed
#
#  为什么：M00 引出后，efhi_0 的三个主口（M_AXI / M_AXI_EV / M_AXI_APS）
#         到 PS HP0 的地址路径断开 ⇒ BD 找不到可分配的 slave segment。
#
#  修法：手工把 SAXIGP2 的 segments 重新 assign 给 efhi_0 的三个地址空间。
#        segments 本身还在（它们属于 PS 的 HP0，现在挂在外部端口
#        S_AXI_HP0_FPD_0 上），只是失去了到 master 的路径。
#
#  若 assign 也失败：把 HP0 的 segment 重建（create_bd_addr_seg）
# ============================================================================

set proj_file "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set bd_file   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/bd/system/system.bd"

open_project $proj_file
open_bd_design $bd_file

puts "=== 当前所有 addr_segs ==="
foreach s [get_bd_addr_segs -quiet] {
    puts "  SEG $s"
}

puts "=== 当前所有 addr_spaces ==="
foreach a [get_bd_addr_spaces -quiet] {
    puts "  SPACE $a"
}

puts "=== 当前顶层接口端口 ==="
foreach p [get_bd_intf_ports -quiet] {
    puts "  PORT $p"
}

# ---- 把 SAXIGP2 的 segments 重新 assign 给 efhi_0 的三个地址空间 ----
set hp0_segs [get_bd_addr_segs -quiet zynq_ultra_ps_e_0/SAXIGP2/*]
puts "=== 找到 [llength $hp0_segs] 个 SAXIGP2 segment ==="

foreach m {M_AXI M_AXI_EV M_AXI_APS} {
    set sp [get_bd_addr_spaces -quiet efhi_0/$m]
    if {[llength $sp] == 0} {
        puts "  !! 地址空间 efhi_0/$m 不存在，跳过"
        continue
    }
    foreach s $hp0_segs {
        if {[catch {assign_bd_address -target_address_space $sp $s} err]} {
            puts "  !! assign $s -> efhi_0/$m 失败：$err"
        } else {
            puts "  OK assign $s -> efhi_0/$m"
        }
    }
}

save_bd_design

# ---- 重新 generate ----
if {[catch {generate_target all [get_files $bd_file]} err2]} {
    puts "=== generate_target 仍失败：$err2 ==="
} else {
    puts "=== generate_target 成功 ==="
}

puts "=== BD_FIX_DONE ==="
exit 0
