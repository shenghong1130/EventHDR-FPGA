# ============================================================================
#  bd_expose_m00.tcl —— 把 axi_smc_data.M00_AXI 与 PS 的 S_AXI_HP0_FPD 引出为顶层端口
#
#  目的（§166）：
#    板级 TB（tb_xsim_board）要真正验证事件通路数据，就必须把
#    PS VIP 的 HP0 从 "axi_smc_data.M00_AXI" 上摘掉
#    —— 否则 TB 里 force 响应信号时，PS VIP 内部状态机仍在跑，
#       两套从机同时计数 ⇒
#         Fatal: Write transfer did not receive correct number of beats
#                Expected (2) beats got (1) beats
#       （实测证据：日志里 S_AXI_HP0_FPD SLAVE WRITE : final_address 7400000
#         说明 PS VIP 仍在接收同一批写事务）
#
#  改法：
#    断开 net "axi_smc_data_M00_AXI"（原本连 axi_smc_data/M00_AXI ↔ zynq/S_AXI_HP0_FPD）
#    把两端各自引出为 BD 顶层端口
#      ⇒ M00_AXI_0        （SMC 的 AXI 主口）
#      ⇒ S_AXI_HP0_FPD_0  （PS 的 AXI 从口）
#    然后由 efhi_axu15eg_top.v 用 `ifdef SIM_EV_VIP 决定：
#      上板：两者在 top 内部直连（功能完全等价于改动前）
#      仿真：两者都引出到 TOP 端口，TB 里把 M00_AXI_0 接 axi_vip_ev128，
#            S_AXI_HP0_FPD_0 悬空（PS VIP 看不到任何事务）
#
#  用法（Vivado 2022.2 batch）：
#    vivado -mode batch -source bd_expose_m00.tcl
#
#  回退：
#    system.bd 已备份为 system.bd.bak_20261102_m00ext
# ============================================================================

set proj_file "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/fpga/vivado_proj_t22/efhi_axu15eg.xpr"
set bd_file   "D:/1.Project/3DGS/DVS_camera/efhi_opt_ai/fpga/vivado_proj_t22/efhi_axu15eg.srcs/sources_1/bd/system/system.bd"

open_project $proj_file
open_bd_design $bd_file

puts "=== 改动前的接口 net ==="
foreach n [get_bd_intf_nets] {
    puts "  net $n : [get_property CONFIG.interface_ports $n]"
}

# ---- 1) 断开 M00 ↔ HP0 ----
if {[llength [get_bd_intf_nets -quiet axi_smc_data_M00_AXI]] > 0} {
    delete_bd_objs [get_bd_intf_nets axi_smc_data_M00_AXI]
    puts "=== 已断开 net axi_smc_data_M00_AXI ==="
} else {
    puts "=== 警告：net axi_smc_data_M00_AXI 不存在（可能已改过）==="
}

# ---- 2) 两端各自引出为顶层端口 ----
make_bd_intf_pins_external [get_bd_intf_pins axi_smc_data/M00_AXI]
make_bd_intf_pins_external [get_bd_intf_pins zynq_ultra_ps_e_0/S_AXI_HP0_FPD]

puts "=== 改动后的顶层接口端口 ==="
foreach p [get_bd_intf_ports] {
    puts "  port $p  (name=[get_property name $p])"
}

save_bd_design
generate_target all [get_files $bd_file]

puts "=== BD_DONE ==="
exit 0
